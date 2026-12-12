import Foundation

/// A group of things the app can clean.
public enum CleanupCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case appLeftovers
    case caches
    case logs
    case developer
    case installers
    case mailAttachments
    case backups
    /// Personal files the user picks in Large & Old Files. Never selected automatically.
    case largeFiles
    /// Copies found by the duplicate finder. One copy of every file always stays.
    case duplicates

    public var id: String { rawValue }

    /// The categories a full scan looks at, in the order the sidebar shows them.
    public static let cleanupCategories: [CleanupCategory] = [
        .appLeftovers, .caches, .logs, .developer, .installers, .mailAttachments, .backups
    ]

    /// Categories whose items are the user's own files, chosen one by one.
    /// The safety policy lets these reach personal folders such as Documents.
    public var holdsPersonalFiles: Bool {
        self == .largeFiles || self == .duplicates
    }

    public var title: String {
        switch self {
        case .appLeftovers: return "App Leftovers"
        case .caches: return "Caches"
        case .logs: return "Logs & Crash Reports"
        case .developer: return "Developer Files"
        case .installers: return "Old Installers"
        case .mailAttachments: return "Mail Attachments"
        case .backups: return "Backups & Snapshots"
        case .largeFiles: return "Large & Old Files"
        case .duplicates: return "Duplicates"
        }
    }

    public var summary: String {
        switch self {
        case .appLeftovers:
            return "Settings, support files and containers left behind by apps that are no longer installed."
        case .caches:
            return "Temporary files apps keep to load faster. Apps rebuild them when needed."
        case .logs:
            return "Diagnostic logs and crash reports written by apps."
        case .developer:
            return "Build products, simulator caches and package-manager caches that tools can download or rebuild."
        case .installers:
            return "Disk images and installer packages in your Downloads folder."
        case .mailAttachments:
            return "Copies of attachments Mail saved when you opened them. The attachments stay in your emails."
        case .backups:
            return "iPhone and iPad backups made by Finder. Never selected for you."
        case .largeFiles:
            return "Big files you haven't opened in a long time."
        case .duplicates:
            return "Identical copies of the same file, and photos that are nearly the same."
        }
    }

    public var symbolName: String {
        switch self {
        case .appLeftovers: return "shippingbox"
        case .caches: return "archivebox"
        case .logs: return "doc.text.magnifyingglass"
        case .developer: return "hammer"
        case .installers: return "arrow.down.doc"
        case .mailAttachments: return "paperclip"
        case .backups: return "externaldrive"
        case .largeFiles: return "doc.zipper"
        case .duplicates: return "doc.on.doc"
        }
    }

    /// Lower number wins when two scanners report the same path with equal confidence.
    var priority: Int {
        switch self {
        case .appLeftovers: return 0
        case .developer: return 1
        case .caches: return 2
        case .logs: return 3
        case .installers: return 4
        case .mailAttachments: return 5
        case .backups: return 6
        case .largeFiles: return 7
        case .duplicates: return 8
        }
    }
}

/// How sure the scanner is that an item is safe to remove.
/// Only `.high` items are selected automatically.
public enum Confidence: Int, Codable, Sendable, Comparable, CaseIterable {
    case low = 0
    case medium = 1
    case high = 2

    public static func < (lhs: Confidence, rhs: Confidence) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .low: return "Check first"
        case .medium: return "Likely safe"
        case .high: return "Safe"
        }
    }

    public func downgraded() -> Confidence {
        Confidence(rawValue: max(0, rawValue - 1)) ?? .low
    }
}

/// One file or folder that can be moved to the Trash.
public struct CleanableItem: Identifiable, Hashable, Sendable, Codable {
    public var id: String { url.path }
    public let url: URL
    public let category: CleanupCategory
    /// Where the item lives, for example "Application Support" or "Preferences".
    public let locationLabel: String
    /// A readable owner, for example "VLC" or "npm cache".
    public let ownerName: String
    /// The bundle identifier the item belongs to, when known.
    public let ownerIdentifier: String?
    public var sizeInBytes: Int64
    public let lastModified: Date?
    public var confidence: Confidence
    /// A plain-language explanation shown to the user.
    public var reason: String
    /// When the user last opened the file, if macOS knows.
    public var lastUsed: Date?
    /// What kind of file it is, for personal files.
    public var kind: FileKind?

    public init(
        url: URL,
        category: CleanupCategory,
        locationLabel: String,
        ownerName: String,
        ownerIdentifier: String?,
        sizeInBytes: Int64,
        lastModified: Date?,
        confidence: Confidence,
        reason: String,
        lastUsed: Date? = nil,
        kind: FileKind? = nil
    ) {
        self.url = url
        self.category = category
        self.locationLabel = locationLabel
        self.ownerName = ownerName
        self.ownerIdentifier = ownerIdentifier
        self.sizeInBytes = sizeInBytes
        self.lastModified = lastModified
        self.confidence = confidence
        self.reason = reason
        self.lastUsed = lastUsed
        self.kind = kind
    }

    public var name: String { url.lastPathComponent }

    /// The path with the home folder shown as `~`.
    public func displayPath(home: URL) -> String {
        let homePath = home.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }
}

/// The result of one scan.
public struct ScanReport: Sendable {
    public let items: [CleanableItem]
    public let startedAt: Date
    public let finishedAt: Date

    public init(items: [CleanableItem], startedAt: Date, finishedAt: Date) {
        self.items = items
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    public func items(in category: CleanupCategory) -> [CleanableItem] {
        items.filter { $0.category == category }
    }

    public func totalSize(in category: CleanupCategory? = nil) -> Int64 {
        items.reduce(0) { total, item in
            guard category == nil || item.category == category else { return total }
            return total + item.sizeInBytes
        }
    }

    /// A copy without the given paths, used after items are moved to the Trash.
    public func removing(paths: Set<String>) -> ScanReport {
        ScanReport(items: items.filter { !paths.contains($0.id) }, startedAt: startedAt, finishedAt: finishedAt)
    }
}

/// Space on the startup volume.
public struct DiskStatus: Sendable, Equatable {
    public let totalBytes: Int64
    public let availableBytes: Int64

    public var usedBytes: Int64 { max(0, totalBytes - availableBytes) }
    public var usedFraction: Double {
        totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0
    }

    public static func current(for url: URL = FileManager.default.homeDirectoryForCurrentUser) -> DiskStatus? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return DiskStatus(totalBytes: Int64(total), availableBytes: available)
    }
}
