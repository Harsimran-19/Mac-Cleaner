import Foundation

/// The last line of defence: every path is checked here before it is moved to the Trash.
///
/// The rules are deliberately strict. An item is allowed only when it is:
/// - an app bundle in /Applications or ~/Applications that is not made by Apple, or
/// - inside one of a few known folders in the home folder (Library, Downloads and some tool caches),
///   at least two levels deep, outside protected data such as Mail, Photos, Keychains and iCloud,
///   and not named after an Apple bundle identifier.
public struct SafetyPolicy: Sendable {
    public enum Violation: Error, LocalizedError, Equatable {
        case outsideAllowedArea(String)
        case protectedLocation(String)
        case appleItem(String)

        public var errorDescription: String? {
            switch self {
            case .outsideAllowedArea(let path):
                return "\(path) is outside the folders Mac Cleaner is allowed to clean."
            case .protectedLocation(let path):
                return "\(path) is a protected location and was not touched."
            case .appleItem(let path):
                return "\(path) belongs to macOS and was not touched."
            }
        }
    }

    public let home: URL

    /// Top-level folders in the home folder that may contain removable items.
    static let allowedHomeFolders: Set<String> = [
        "Library", "Downloads", "Applications", ".cache", ".npm", ".gradle", ".cargo", "go", ".cocoapods"
    ]

    /// Paths under ~/Library that hold personal data or system state. Never touched, nor anything inside.
    static let protectedLibraryPaths: [String] = [
        "Accounts", "Application Support/AddressBook", "Application Support/CallHistoryDB",
        "Application Support/MobileSync", "Application Support/com.apple.TCC", "Biome", "Calendars",
        "CloudStorage", "Cookies/Cookies.binarycookies", "DuetExpertCenter", "Group Containers/group.com.apple",
        "IdentityServices", "Keychains", "Mail", "Messages", "Metadata", "Mobile Documents",
        "PersonalizationPortrait", "Photos", "Safari", "Sharing", "Suggestions", "Trial"
    ]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func isAllowed(_ url: URL) -> Bool {
        (try? check(url)) != nil
    }

    public func check(_ url: URL) throws {
        let path = Self.canonicalPath(url)
        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path

        if url.pathExtension == "app" {
            for applications in ["/Applications", homePath + "/Applications"] where path.hasPrefix(applications + "/") {
                if let identifier = Self.bundleIdentifier(ofAppAt: url), Identifier.isApple(identifier) {
                    throw Violation.appleItem(path)
                }
                return
            }
        }

        guard path.hasPrefix(homePath + "/") else {
            throw Violation.outsideAllowedArea(path)
        }

        let relative = String(path.dropFirst(homePath.count + 1))
        let components = relative.split(separator: "/").map(String.init)

        // Never remove a folder directly in the home folder, such as ~/Library or ~/Downloads itself.
        guard components.count >= 2, Self.allowedHomeFolders.contains(components[0]) else {
            throw Violation.protectedLocation(path)
        }

        if components[0] == "Library" {
            // Never remove ~/Library/Caches, ~/Library/Preferences and other top-level Library folders.
            guard components.count >= 3 else { throw Violation.protectedLocation(path) }
            let libraryRelative = components.dropFirst().joined(separator: "/")
            for protected in Self.protectedLibraryPaths
            where libraryRelative == protected || libraryRelative.hasPrefix(protected + "/")
                || libraryRelative.hasPrefix(protected + ".") {
                throw Violation.protectedLocation(path)
            }
        }

        if components.contains(where: { Identifier.isApple($0) }) {
            throw Violation.appleItem(path)
        }
    }

    /// Standardizes the path and resolves symbolic links in its parent folders,
    /// but not in the item itself: a link is removed as a link, never followed.
    static func canonicalPath(_ url: URL) -> String {
        let standardized = url.standardizedFileURL
        let parent = standardized.deletingLastPathComponent().resolvingSymlinksInPath()
        return parent.appendingPathComponent(standardized.lastPathComponent).path
    }

    static func bundleIdentifier(ofAppAt url: URL) -> String? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard let dictionary = NSDictionary(contentsOf: plist) as? [String: Any] else { return nil }
        return dictionary["CFBundleIdentifier"] as? String
    }
}
