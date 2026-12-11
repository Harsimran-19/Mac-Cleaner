import Foundation

/// A folder in ~/Library where apps keep per-app data.
struct LibraryLocation: Sendable {
    let relativePath: String
    let label: String
    /// Whether plain names ("Slack") count, not only bundle identifiers ("com.tinyspeck.slackmacgap").
    let allowsNameMatching: Bool
    let isGroupContainers: Bool

    init(_ relativePath: String, _ label: String, names: Bool = false, groups: Bool = false) {
        self.relativePath = relativePath
        self.label = label
        self.allowsNameMatching = names
        self.isGroupContainers = groups
    }

    static let all: [LibraryLocation] = [
        LibraryLocation("Application Support", "Application Support", names: true),
        LibraryLocation("Caches", "Caches", names: true),
        LibraryLocation("Preferences", "Preferences"),
        LibraryLocation("Containers", "Container"),
        LibraryLocation("Group Containers", "Group Container", names: true, groups: true),
        LibraryLocation("Logs", "Logs", names: true),
        LibraryLocation("Saved Application State", "Saved Window State"),
        LibraryLocation("HTTPStorages", "Web Storage"),
        LibraryLocation("WebKit", "WebKit Data"),
        LibraryLocation("Cookies", "Cookies"),
        LibraryLocation("Application Scripts", "Application Scripts")
    ]

    static let launchAgents = LibraryLocation("LaunchAgents", "Login Item")
    static let preferencesByHost = LibraryLocation("Preferences/ByHost", "Preferences")

    enum Candidate: Equatable {
        case bundleID(String)
        case name(String)
        case ignore
    }

    private static let strippedExtensions = [".plist", ".savedState", ".binarycookies"]

    func candidate(for entryName: String) -> Candidate {
        var base = entryName
        for suffix in Self.strippedExtensions where base.hasSuffix(suffix) {
            base.removeLast(suffix.count)
            break
        }
        if isGroupContainers { base = Identifier.strippingGroupPrefix(base) }
        guard !base.isEmpty, !base.hasPrefix(".") else { return .ignore }
        if Identifier.looksLikeBundleID(base) { return .bundleID(base) }
        guard allowsNameMatching else { return .ignore }
        let normalized = Identifier.normalizedName(base)
        if normalized.isEmpty
            || Identifier.knownSystemNames.contains(normalized)
            || Identifier.looksLikeDaemonName(base)
            || base.lowercased().contains("apple") {
            return .ignore
        }
        return .name(base)
    }
}

/// A login item from ~/Library/LaunchAgents.
struct LaunchAgent {
    let url: URL
    let label: String?
    let programPath: String?

    init?(url: URL) {
        guard url.pathExtension == "plist",
              let dictionary = NSDictionary(contentsOf: url) as? [String: Any] else { return nil }
        self.url = url
        label = dictionary["Label"] as? String
        programPath = (dictionary["Program"] as? String) ?? (dictionary["ProgramArguments"] as? [String])?.first
    }

    var identifier: String {
        label ?? url.deletingPathExtension().lastPathComponent
    }

    /// True when the agent points at an absolute path that no longer exists.
    var isBroken: Bool {
        guard let path = programPath, path.hasPrefix("/") else { return false }
        return !FileManager.default.fileExists(atPath: path)
    }
}
