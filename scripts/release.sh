#!/usr/bin/env bash
# Builds a signed, notarized and stapled Mac Cleaner DMG ready to put on your website.
#
# One-time setup (see README > Releasing):
#   1. Config/Local.xcconfig with your Team ID and bundle identifier.
#   2. A "Developer ID Application" certificate in your login keychain (Xcode > Settings > Accounts).
#   3. A notarytool profile:
#        xcrun notarytool store-credentials MacCleanerNotary \
#          --apple-id you@example.com --team-id ABCDE12345 --password <app-specific-password>
#
# Usage: scripts/release.sh
set -euo pipefail

cd "$(dirname "$0")/.."
NOTARY_PROFILE="${NOTARY_PROFILE:-MacCleanerNotary}"
BUILD_DIR="build/release"
APP_NAME="Mac Cleaner"

command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen"; exit 1; }

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

echo "==> Generating Xcode project"
xcodegen generate --quiet

echo "==> Running CleanerKit tests"
swift test --package-path Packages/CleanerKit

echo "==> Archiving"
xcodebuild -project MacCleaner.xcodeproj -scheme MacCleaner -configuration Release \
  -archivePath "$BUILD_DIR/MacCleaner.xcarchive" -destination 'generic/platform=macOS' \
  MC_CODE_SIGN_IDENTITY="Apple Development" -allowProvisioningUpdates -quiet archive

echo "==> Exporting with Developer ID"
xcodebuild -exportArchive -archivePath "$BUILD_DIR/MacCleaner.xcarchive" \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$BUILD_DIR/export" -allowProvisioningUpdates

APP="$BUILD_DIR/export/$APP_NAME.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="$BUILD_DIR/MacCleaner-$VERSION.dmg"

echo "==> Checking signature"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Notarizing app"
ditto -c -k --keepParent "$APP" "$BUILD_DIR/MacCleaner.zip"
xcrun notarytool submit "$BUILD_DIR/MacCleaner.zip" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"

echo "==> Building DMG"
STAGING="$BUILD_DIR/dmg"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -ov -format UDZO "$DMG"

IDENTITY=$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)"/\1/')
codesign --sign "$IDENTITY" --timestamp "$DMG"

echo "==> Notarizing DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

echo
echo "Done: $DMG"
echo "For auto-updates, run Sparkle's generate_appcast on the folder that holds your DMGs (see README)."
