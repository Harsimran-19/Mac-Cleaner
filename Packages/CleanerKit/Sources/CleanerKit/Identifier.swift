import Foundation

/// Helpers for reasoning about bundle identifiers and folder names.
enum Identifier {
    private static let bundleIDRegex = try! NSRegularExpression(
        pattern: "^[A-Za-z0-9_-]+(\\.[A-Za-z0-9_-]+){2,}$"
    )
    private static let teamPrefixRegex = try! NSRegularExpression(pattern: "^[A-Z0-9]{10}\\.")

    /// Second-level prefixes shared by many unrelated developers, so they say nothing about ownership.
    static let genericVendors: Set<String> = [
        "com.github", "io.github", "com.googlecode", "net.sourceforge", "org.sparkle-project",
        "com.electron", "org.chromium", "com.example", "org.example", "com.company", "com.yourcompany",
        "org.nodejs", "org.python", "com.unity3d", "com.squirrel"
    ]

    /// Names Apple and macOS use for their own folders in ~/Library. Compared after `normalizedName`.
    static let knownSystemNames: Set<String> = {
        let names = [
            "AddressBook", "Accounts", "Animoji", "AppStore", "Assistant", "Audio", "Biome", "Books",
            "CallHistoryDB", "CallHistoryTransactions", "CloudDocs", "CloudKit", "ColorSync", "ContextStoreAgent",
            "CoreAudio", "CoreSimulator", "CrashReporter", "Calendar", "Caches", "Containers", "Developer",
            "DiagnosticReports", "DiskImages", "Dock", "DuetExpertCenter", "FaceTime", "FamilyCircle",
            "FileProvider", "Finder", "FontCollections", "Fonts", "GameKit", "GeoServices", "Group Containers",
            "HomeKit", "iCloud", "iMessage", "Keyboard Services", "Knowledge", "LanguageModeling", "Logs",
            "Mail", "Maps", "Messages", "Metadata", "MobileSync", "Music", "News", "Notes", "PassKit", "Passes",
            "Photos", "Podcasts", "PreferencePanes", "Printers", "Quick Look", "QuickLook", "Reminders", "Safari",
            "Screen Savers", "Services", "Sharing", "Siri", "Sounds", "Spelling", "Spotlight", "Stocks",
            "SyncServices", "Trial", "TV", "Ubiquity", "Weather", "WebKit", "Xcode", "default.store",
            "icdd", "akd", "IdentityServices", "PersonalizationPortrait", "Suggestions", "VoiceTrigger",
            "Shortcuts", "Wallpaper", "Calculator", "Preview", "TextEdit", "Automator", "Screenshots",
            "SoftwareUpdate", "Installer", "Bluetooth", "AirPort", "Bootstrap", "SESStorage", "AppleMediaServices",
            "MediaAnalysis", "GoogleSoftwareUpdate", "com.crashlytics", "io.fabric"
        ]
        return Set(names.map(normalizedName))
    }()

    static func looksLikeBundleID(_ value: String) -> Bool {
        let range = NSRange(value.startIndex..., in: value)
        return bundleIDRegex.firstMatch(in: value, range: range) != nil
    }

    static func isApple(_ identifier: String) -> Bool {
        let lower = identifier.lowercased()
        return lower.hasPrefix("com.apple.")
            || lower.hasPrefix("group.com.apple.")
            || lower.contains(".com.apple.")
            || lower == "com.apple"
    }

    /// Lowercase letters and digits only: "Visual Studio Code" becomes "visualstudiocode".
    static func normalizedName(_ value: String) -> String {
        String(value.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// "com.google.Chrome" becomes "com.google".
    static func vendorPrefix(_ identifier: String) -> String? {
        let parts = identifier.lowercased().split(separator: ".")
        guard parts.count >= 3 else { return nil }
        return parts[0...1].joined(separator: ".")
    }

    /// "com.google.Chrome" becomes "google".
    static func vendorToken(_ identifier: String) -> String? {
        let parts = identifier.lowercased().split(separator: ".")
        guard parts.count >= 3 else { return nil }
        return String(parts[1])
    }

    /// Removes the "group." or Team ID prefix of a group container name.
    static func strippingGroupPrefix(_ name: String) -> String {
        if name.hasPrefix("group.") {
            return String(name.dropFirst("group.".count))
        }
        let range = NSRange(name.startIndex..., in: name)
        if teamPrefixRegex.firstMatch(in: name, range: range) != nil {
            return String(name.dropFirst(11))
        }
        return name
    }

    /// Whether a name looks like an Apple background service, such as "accountsd".
    static func looksLikeDaemonName(_ name: String) -> Bool {
        name == name.lowercased()
            && !name.contains(" ")
            && name.hasSuffix("d")
            && name.count <= 28
    }

    /// A readable guess from a bundle identifier: "org.videolan.vlc" becomes "vlc".
    static func friendlyName(_ identifier: String) -> String {
        let parts = identifier.split(separator: ".")
        guard let last = parts.last else { return identifier }
        var candidate = String(last)
        let generic: Set<String> = ["app", "mac", "macos", "osx", "desktop", "helper", "agent", "launcher", "plist"]
        if generic.contains(candidate.lowercased()), parts.count >= 2 {
            candidate = String(parts[parts.count - 2])
        }
        if candidate == candidate.lowercased(), let first = candidate.first {
            candidate = first.uppercased() + candidate.dropFirst()
        }
        return candidate
    }
}

/// Small file system helpers used by the scanners.
enum FS {
    static let fileManager = FileManager.default

    /// Direct children of a folder, without hidden files. Empty when the folder is missing or unreadable.
    static func children(of url: URL, includeHidden: Bool = false) -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        return (try? fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .isSymbolicLinkKey],
            options: options
        )) ?? []
    }

    static func exists(_ url: URL) -> Bool {
        // Does not follow symbolic links, so a broken link still counts as present.
        (try? fileManager.attributesOfItem(atPath: url.path)) != nil
    }

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
    }

    static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// The newest modification date of an item and its direct children.
    /// Cheap enough to run on every candidate, and catches folders an app is still writing into.
    static func latestActivity(_ url: URL) -> Date? {
        var latest = modificationDate(url)
        guard isDirectory(url) else { return latest }
        for child in children(of: url, includeHidden: true) {
            if let date = modificationDate(child), date > (latest ?? .distantPast) {
                latest = date
            }
        }
        return latest
    }
}

/// Measures how much disk space files really use.
public enum DiskUsage {
    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey
    ]

    /// Allocated size of a file, or of everything inside a folder. Symbolic links count as zero.
    public static func allocatedSize(of url: URL) -> Int64 {
        let keySet = Set(keys)
        guard let values = try? url.resourceValues(forKeys: keySet) else { return 0 }
        if values.isSymbolicLink == true { return 0 }
        if values.isDirectory != true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        while let next = enumerator.nextObject() as? URL {
            guard let fileValues = try? next.resourceValues(forKeys: keySet),
                  fileValues.isRegularFile == true else { continue }
            total += Int64(fileValues.totalFileAllocatedSize ?? fileValues.fileAllocatedSize ?? 0)
        }
        return total
    }
}
