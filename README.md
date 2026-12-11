# Mac Cleaner

A native macOS app that finds and safely removes the storage apps leave behind: data from apps you already uninstalled, caches, logs, developer build files and old installers. It also has a full uninstaller that removes an app together with its files.

> "Mac Cleaner" is a working name. Apple's trademark rules discourage putting "Mac" in an app's name, so pick a final name before you publish.

## What it does

| Section | What it finds |
| --- | --- |
| App Leftovers | Folders and files in `~/Library` (Application Support, Caches, Preferences, Containers, Group Containers, Logs, Saved Application State, HTTPStorages, WebKit, Cookies, Application Scripts) named after apps that are no longer installed, plus login items that point to deleted programs |
| Caches | Per-app caches in `~/Library/Caches` and `~/.cache` |
| Logs & Crash Reports | `~/Library/Logs` |
| Developer Files | Xcode DerivedData, simulator caches, device support, archives, npm, Gradle, Cargo, Go and CocoaPods caches |
| Old Installers | `.dmg`, `.pkg`, `.xip` and `.iso` files in Downloads |
| Uninstaller | Any app in `/Applications` or `~/Applications` (or dragged in), with all of its related files |
| History | Every cleanup, with one-click Put Back |

## Design

The interface uses the "Serene Mist" design language: flat surfaces in four soft colours (sky `#B9D8FF`, lilac `#D8C5FF`, mint `#D8F8E7`, fog `#E6E9F0`) with deep indigo ink (`#3D3D66`), pill buttons and no gradients.

- `App/Design/Theme.swift` holds the colours, fonts and shared controls (cards, pill buttons, checkboxes, badges, the spinner).
- `App/Assets.xcassets/Icons` is the app's own icon set: 21 glyphs drawn on a 24-point grid, each in five tints (ink, white, green, rose, muted). Use them through `Glyph(name:)` or `IconTile`.
- Apps are always shown with their real icon, read from macOS. Never draw a letter or a made-up logo in place of an app icon.
- The font is Plus Jakarta Sans (SIL Open Font License, `App/Fonts`), shipped as five static weights and registered through `ATSApplicationFontsPath`.

## Safety model

Safety is the most important feature of a cleaner, so it is enforced in layers:

1. **Nothing is deleted.** Every item goes to the Trash with `FileManager.trashItem`, and History can put it back until the Trash is emptied.
2. **Review first.** Each item has a confidence level. Only **Safe** items are pre-selected. **Likely safe** items are shown but not selected. **Check first** items (folders matched only by a plain name) are hidden unless turned on in Settings.
3. **An app counts as installed** if it is in `/Applications`, `~/Applications`, `/System/Applications`, anywhere Spotlight has indexed (including external drives) or currently running. Helpers and extensions (`com.foo.app.helper`) count as part of their app.
4. **Recently changed items** (3 days by default) are downgraded one level, because something may still be using them.
5. **`SafetyPolicy`** checks every path right before it moves, whatever the UI asked for. It refuses anything outside a short allow-list of home folders, top-level folders such as `~/Library/Caches` itself, Apple identifiers (`com.apple.*`, `group.com.apple.*`), and personal data (Mail, Messages, Photos, Keychains, iCloud Drive, Safari, Calendars and more). It never follows symbolic links.
6. **Apple's own apps** can't be uninstalled.

## Project layout

```
App/                      SwiftUI app (views, AppModel, Sparkle updater)
Packages/CleanerKit/      Scanning, safety and cleaning logic, with unit tests
Config/App.xcconfig       Bundle ID, version, team, update feed
scripts/release.sh        Archive, sign, notarize, staple and build the DMG
project.yml               XcodeGen project definition
.github/workflows/ci.yml  Runs tests and builds the app on every push
```

The Xcode project is generated from `project.yml`, so it never has merge conflicts.

## Build and run

Requirements: macOS 14 or later, Xcode 16 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen generate
open MacCleaner.xcodeproj      # then press ⌘R
```

Run the engine's tests without Xcode:

```bash
swift test --package-path Packages/CleanerKit
```

The app runs without Full Disk Access but sees less. To grant it while developing, add the built app (Product > Show Build Folder in Finder) to System Settings > Privacy & Security > Full Disk Access. macOS ties the permission to the signature, so a locally signed build may need re-adding after you change signing.

## Releasing (Developer ID)

Mac Cleaner is distributed outside the Mac App Store, because the App Store sandbox blocks access to other apps' data in `~/Library`. That means signing with a Developer ID certificate and notarizing with Apple.

1. Join the [Apple Developer Program](https://developer.apple.com/programs/) ($99/year).
2. In Xcode > Settings > Accounts, add your Apple ID, then Manage Certificates > + > **Developer ID Application**.
3. Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your bundle identifier and Team ID.
4. Create an app-specific password at [account.apple.com](https://account.apple.com) and store it for notarization:
   ```bash
   xcrun notarytool store-credentials MacCleanerNotary \
     --apple-id you@example.com --team-id ABCDE12345 --password xxxx-xxxx-xxxx-xxxx
   ```
5. Bump `MC_MARKETING_VERSION` and `MC_BUILD_NUMBER` in `Config/Local.xcconfig`, then run:
   ```bash
   scripts/release.sh
   ```
   You get `build/release/MacCleaner-<version>.dmg`, signed, notarized and stapled, so it opens without Gatekeeper warnings.

## Auto-updates (Sparkle)

Updates use [Sparkle](https://sparkle-project.org) and stay off until you configure them:

1. After the first build, find Sparkle's tools in Xcode's package cache (`DerivedData/.../SourcePackages/artifacts/sparkle/Sparkle/bin`) and run `./generate_keys`. It stores a private key in your keychain and prints a public key.
2. In `Config/Local.xcconfig` set `SPARKLE_PUBLIC_KEY` to that key and `SPARKLE_FEED_URL` to where you'll host `appcast.xml` (write `https:/$()/` instead of `https://`, because `//` starts a comment in xcconfig files).
3. For each release, put the DMG in a folder with the previous ones, run `./generate_appcast <folder>`, and upload the folder to your website.

"Check for Updates…" then appears in the app menu.

## Before you publish

- [ ] Pick the final app name and bundle identifier
- [ ] Check the app icon in `App/Assets.xcassets/AppIcon.appiconset` (a flat lilac mark is in place)
- [ ] Set your Team ID and run `scripts/release.sh`
- [ ] Test on a clean Mac or a new user account: first launch, Full Disk Access, scan, clean, Put Back, uninstall
- [ ] Write a privacy policy (the app collects nothing; say so) and a support page
- [ ] Set up the Sparkle feed and host the DMG
