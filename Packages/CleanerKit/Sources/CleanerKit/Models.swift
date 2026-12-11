import Foundation

/// A group of things the app can clean.
public enum CleanupCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case appLeftovers
    case caches
    case logs
    case developer
    case installers

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appLeftovers: return "App Leftovers"
        case .caches: return "Caches"
        case .logs: return "Logs & Crash Reports"
        case .developer: return "Developer Files"
        case .installers: return "Old Installers"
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
        }
    }

    public var symbolName: String {
        switch self {
        case .appLeftovers: return "shippingbox"
        case .caches: return "archivebox"
        case .logs: return "doc.text.magnifyingglass"
        case .developer: return "hammer"
        case .installers: return "arrow.down.doc"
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

    public init(
        url: URL,
        category: CleanupCategory,
        locationLabel: String,
        ownerName: String,
        ownerIdentifier: String?,
        sizeInBytes: Int64,
        lastModified: Date?,
        confidence: Confidence,
        reason: String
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
