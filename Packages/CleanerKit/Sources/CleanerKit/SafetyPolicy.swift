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

    /// Folders inside Apple's or otherwise protected areas that one category may still clean,
    /// relative to ~/Library. Only items inside them are allowed, never the folder itself.
    static let categoryExceptions: [CleanupCategory: [String]] = [
        .mailAttachments: ["Containers/com.apple.mail/Data/Library/Mail Downloads", "Mail Downloads"],
        .backups: ["Application Support/MobileSync/Backup"]
    ]

    /// Package types that hold a library an app manages. Nothing inside them is ever removed,
    /// and the library itself is never offered as a personal file.
    static let managedLibraryExtensions: Set<String> = [
        "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary", "musiclibrary", "tvlibrary",
        "imovielibrary", "theater", "fcpbundle", "logicx", "band"
    ]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func isAllowed(_ url: URL, category: CleanupCategory? = nil) -> Bool {
        (try? check(url, category: category)) != nil
    }

    /// Checks one path. Without a category, only the strict cleanup rules apply.
    /// `.largeFiles` and `.duplicates` may also reach the user's own folders, because the user picks those files one by one.
    public func check(_ url: URL, category: CleanupCategory? = nil) throws {
        let path = Self.canonicalPath(url)
        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path

        if let category, category.holdsPersonalFiles {
            try checkPersonalFile(path: path, homePath: homePath)
            return
        }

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
            if let category, let exceptions = Self.categoryExceptions[category],
               exceptions.contains(where: { libraryRelative.hasPrefix($0 + "/") }) {
                return
            }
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

    /// The rules for files the user picks: anywhere in a visible folder of the home folder except ~/Library,
    /// at least one level deep, never inside an app-managed library such as the Photos library,
    /// and never inside an app or other package.
    private func checkPersonalFile(path: String, homePath: String) throws {
        guard path.hasPrefix(homePath + "/") else {
            throw Violation.outsideAllowedArea(path)
        }
        let components = String(path.dropFirst(homePath.count + 1)).split(separator: "/").map(String.init)
        guard components.count >= 2,
              let top = components.first,
              !top.hasPrefix("."),
              top != "Library" else {
            throw Violation.protectedLocation(path)
        }
        for (index, component) in components.enumerated() {
            let ext = (component as NSString).pathExtension.lowercased()
            if Self.managedLibraryExtensions.contains(ext) {
                throw Violation.protectedLocation(path)
            }
            // Something inside a package, such as a file inside an app bundle.
            if index < components.count - 1, !ext.isEmpty, Self.isPackage(components.prefix(index + 1), homePath: homePath) {
                throw Violation.protectedLocation(path)
            }
        }
        if components.contains(where: { Identifier.isApple($0) }) {
            throw Violation.appleItem(path)
        }
    }

    private static func isPackage(_ components: ArraySlice<String>, homePath: String) -> Bool {
        let url = URL(fileURLWithPath: homePath).appendingPathComponent(components.joined(separator: "/"))
        if let isPackage = (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage {
            return isPackage
        }
        return ["app", "bundle", "framework", "plugin", "kext"].contains(url.pathExtension.lowercased())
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
