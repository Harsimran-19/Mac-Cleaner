# Mac Cleaner

A native macOS app that finds and safely removes the storage apps leave behind: data from apps you already uninstalled, caches, logs, developer build files and old installers. It also has a full uninstaller that removes an app together with its files, tools that find large files, duplicates and what fills the disk, and a menu bar item that keeps an eye on free space.

> "Mac Cleaner" is a working name. Apple's trademark rules discourage putting "Mac" in an app's name, so pick a final name before you publish.

## What it does

| Section | What it finds |
| --- | --- |
| App Leftovers | Folders and files in `~/Library` (Application Support, Caches, Preferences, Containers, Group Containers, Logs, Saved Application State, HTTPStorages, WebKit, Cookies, Application Scripts) named after apps that are no longer installed, plus login items that point to deleted programs |
| Caches | Per-app caches in `~/Library/Caches` and `~/.cache` |
| Logs & Crash Reports | `~/Library/Logs` |
| Developer Files | Xcode DerivedData, simulator caches, device support, archives, npm, Gradle, Cargo, Go and CocoaPods caches |
| Old Installers | `.dmg`, `.pkg`, `.xip` and `.iso` files in Downloads |
| Mail Attachments | Attachments Mail saved to its downloads folder |
| Device Backups | iPhone and iPad backups in `~/Library/Application Support/MobileSync/Backup` (never pre-selected) |
| Uninstaller | Any app in `/Applications` or `~/Applications` (or dragged in), with all of its related files |
| History | Every cleanup, with one-click Put Back |
| Large & Old Files (Pro) | Big files in your home folders that you haven't opened in months, using Spotlight's last-opened date |
| Duplicates (Pro) | Exact copies (matched by content, so renamed copies count) and bursts of similar photos, keeping the sharpest |
| Disk Map (Pro) | A map of the whole disk where every block is drawn to scale |
| Menu bar | Free space at a glance, low storage alerts, and quick cleans |
| Leftovers watcher (Pro) | Notices when you drag an app to the Trash and offers to clear what it left |
| Scheduled cleans (Pro) | Moves Safe items to the Trash weekly or monthly |

Developer Files also covers Xcode simulators (unavailable ones are Safe, unused ones are Likely safe), Homebrew, pip and Yarn caches.

## Free and Pro

The free version scans everything, cleans every category, uninstalls apps and keeps History. Pro is a one-time purchase ($19, up to 3 Macs) that unlocks Large & Old Files, Duplicates, Disk Map, the leftovers watcher and scheduled cleans.

Licenses are sold through [Polar](https://polar.sh). The app checks keys with Polar's public customer portal API (`App/Pro/ProStore.swift`), so no server or secret is needed:

1. Create a Polar organization and a product called Pro: one-time price, with the **License keys** benefit and an activation limit of 3.
2. Copy the organization ID (Settings > General) and the product's checkout link.
3. Set them as `MC_LICENSE_ORG_ID` and `MC_CHECKOUT_URL` in `Config/Local.xcconfig`, or as the `POLAR_ORGANIZATION_ID` and `POLAR_CHECKOUT_URL` repository variables for GitHub releases.

While the organization ID is empty, the build is a test build and every Pro feature is on.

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
.github/workflows/ci.yml  Runs tests and builds a test DMG on every push
.github/workflows/release.yml  Publishes a GitHub Release (DMG and update feed) for each v* tag
docs/                     The website (GitHub Pages): landing page and privacy policy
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

## Releasing from GitHub (no Developer ID yet)

Push a version tag and `.github/workflows/release.yml` builds the app, runs the tests and publishes a GitHub Release with `MacCleaner.dmg` (and `appcast.xml` once updates are set up):

```bash
git tag v1.1.0
git push origin v1.1.0
```

The website's download button points to `releases/latest/download/MacCleaner.dmg`, so it always serves the newest release. These builds are signed ad hoc, so macOS asks people to confirm the first time they open the app (Control-click > Open, or System Settings > Privacy & Security > Open Anyway), and may ask for Full Disk Access again after an update. Both go away once you sign with a Developer ID.

## Auto-updates (Sparkle)

Updates use [Sparkle](https://sparkle-project.org). Every update is checked against your EdDSA key, which works with ad hoc builds too. To turn them on for GitHub releases:

1. On your Mac, download the latest `Sparkle-2.x.tar.xz` from [Sparkle's releases](https://github.com/sparkle-project/Sparkle/releases) and unpack it.
2. Run `./bin/generate_keys`. It saves a private key in your keychain and prints the public key.
3. Run `./bin/generate_keys -x sparkle_private_key.txt` to export the private key.
4. In the repository's Settings > Secrets and variables > Actions, add a **secret** `SPARKLE_PRIVATE_KEY` with the contents of that file, and a **variable** `SPARKLE_PUBLIC_KEY` with the public key. Then delete the exported file and keep the key in your keychain as a backup: losing it means installed copies can't be updated.

The next tagged release includes `appcast.xml`, and every copy installed from then on checks `releases/latest/download/appcast.xml`. Copies installed before keys were set up have no feed, so ask those people to download once more.

For your own builds, set `SPARKLE_PUBLIC_KEY` and `SPARKLE_FEED_URL` in `Config/Local.xcconfig` (write `https:/$()/` instead of `https://`, because `//` starts a comment in xcconfig files).

## Website

`docs/` is a static site: the landing page, the privacy policy, and the fonts and screenshots it uses. To publish it, open the repository's Settings > Pages and choose **Deploy from a branch**, `main`, `/docs`. Once you have a Polar checkout link, point the Pro card's button in `docs/index.html` at it and change its label to "Buy Pro".

## Before you publish

- [ ] Pick the final app name and bundle identifier
- [ ] Check the app icon in `App/Assets.xcassets/AppIcon.appiconset` (a flat lilac mark is in place)
- [ ] Set your Team ID and run `scripts/release.sh`
- [ ] Test on a clean Mac or a new user account: first launch, Full Disk Access, scan, clean, Put Back, uninstall
- [ ] Check the privacy policy in `docs/privacy.html` and add a support page
- [ ] Set up the Sparkle keys (above) before the first public release
- [ ] Set up the Polar product and the repository variables
- [ ] Turn on GitHub Pages for `docs/`
