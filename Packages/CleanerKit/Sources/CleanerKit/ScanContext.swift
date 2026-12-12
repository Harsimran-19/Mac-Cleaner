import Foundation

/// Everything a scanner needs, passed in so tests can use a fake home folder.
public struct ScanContext: Sendable {
    public let home: URL
    public let installedApps: InstalledAppIndex
    public let runningBundleIDs: Set<String>
    public let now: Date
    /// Items changed more recently than this are treated as possibly in use and never pre-selected.
    public let recentActivityWindow: TimeInterval
    public let policy: SafetyPolicy

    public init(
        home: URL,
        installedApps: InstalledAppIndex,
        runningBundleIDs: Set<String> = [],
        now: Date = Date(),
        recentActivityWindow: TimeInterval = 3 * 24 * 60 * 60,
        policy: SafetyPolicy? = nil
    ) {
        self.home = home
        self.installedApps = installedApps
        self.runningBundleIDs = Set(runningBundleIDs.map { $0.lowercased() })
        self.now = now
        self.recentActivityWindow = recentActivityWindow
        self.policy = policy ?? SafetyPolicy(home: home)
    }

    func library(_ relativePath: String) -> URL {
        home.appendingPathComponent("Library").appendingPathComponent(relativePath)
    }

    func isRecentlyActive(_ url: URL) -> Bool {
        guard recentActivityWindow > 0, let date = FS.latestActivity(url) else { return false }
        return now.timeIntervalSince(date) < recentActivityWindow
    }

    func isRunning(_ identifier: String) -> Bool {
        let id = identifier.lowercased()
        return runningBundleIDs.contains { id == $0 || id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }
    }
}

public protocol CleanupScanner: Sendable {
    var category: CleanupCategory { get }
    func scan(_ context: ScanContext) -> [CleanableItem]
}

/// Runs scanners in parallel and merges their results.
public struct ScanEngine: Sendable {
    public let scanners: [any CleanupScanner]

    public init(scanners: [any CleanupScanner] = ScanEngine.defaultScanners) {
        self.scanners = scanners
    }

    public static var defaultScanners: [any CleanupScanner] {
        [LeftoverScanner(), CacheScanner(), LogScanner(), DeveloperScanner(), SimulatorScanner(), InstallerScanner(),
         MailAttachmentScanner(), DeviceBackupScanner()]
    }

    public func scan(
        context: ScanContext,
        categories: Set<CleanupCategory> = Set(CleanupCategory.allCases)
    ) async -> ScanReport {
        let started = Date()
        let selected = scanners.filter { categories.contains($0.category) }
        let found = await withTaskGroup(of: [CleanableItem].self) { group -> [CleanableItem] in
            for scanner in selected {
                group.addTask(priority: .userInitiated) { scanner.scan(context) }
            }
            var all: [CleanableItem] = []
            for await items in group { all.append(contentsOf: items) }
            return all
        }
        let merged = Self.merge(found)
        return ScanReport(items: merged, startedAt: started, finishedAt: Date())
    }

    /// Keeps one entry per path (the most confident, then by category priority)
    /// and drops items inside another reported folder, so nothing is counted twice.
    static func merge(_ items: [CleanableItem]) -> [CleanableItem] {
        let ranked = items.sorted {
            if $0.confidence != $1.confidence { return $0.confidence > $1.confidence }
            return $0.category.priority < $1.category.priority
        }
        // Compare canonical paths, so /var/x and /private/var/x count as the same place.
        var byPath: [String: CleanableItem] = [:]
        for item in ranked {
            let key = SafetyPolicy.canonicalPath(item.url)
            if byPath[key] == nil { byPath[key] = item }
        }
        let paths = Set(byPath.keys)
        let unique = byPath.filter { path, _ in
            var parent = (path as NSString).deletingLastPathComponent
            while parent.count > 1 {
                if paths.contains(parent) { return false }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return true
        }.values
        return unique.sorted { $0.sizeInBytes > $1.sizeInBytes }
    }
}
