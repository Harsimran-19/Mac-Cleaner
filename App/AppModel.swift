import AppKit
import CleanerKit
import Observation
import SwiftUI

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case cleaning
    }

    // MARK: State

    var phase: Phase = .idle
    var hasFullDiskAccess = FullDiskAccess.isGranted()
    var report: ScanReport?
    var selection: Set<String> = []
    var history: [CleanupRecord] = []
    var lastOutcome: CleanupOutcome?
    var errorMessage: String?
    var diskStatus: DiskStatus?
    var userApps: [InstalledApp] = []
    var isLoadingApps = false

    var showLowConfidence: Bool {
        didSet { UserDefaults.standard.set(showLowConfidence, forKey: Keys.showLowConfidence) }
    }

    var recentActivityDays: Int {
        didSet { UserDefaults.standard.set(recentActivityDays, forKey: Keys.recentActivityDays) }
    }

    let home = FileManager.default.homeDirectoryForCurrentUser

    // MARK: Services

    private let policy: SafetyPolicy
    private let historyStore: HistoryStore
    private let cleaner: Cleaner
    private let engine = ScanEngine()

    private enum Keys {
        static let showLowConfidence = "showLowConfidence"
        static let recentActivityDays = "recentActivityDays"
    }

    init() {
        UserDefaults.standard.register(defaults: [Keys.showLowConfidence: false, Keys.recentActivityDays: 3])
        showLowConfidence = UserDefaults.standard.bool(forKey: Keys.showLowConfidence)
        recentActivityDays = UserDefaults.standard.integer(forKey: Keys.recentActivityDays)
        policy = SafetyPolicy(home: FileManager.default.homeDirectoryForCurrentUser)
        historyStore = HistoryStore(fileURL: HistoryStore.defaultFileURL())
        cleaner = Cleaner(policy: policy, history: historyStore)
        diskStatus = DiskStatus.current()
        Task { await reloadHistory() }
    }

    // MARK: Permissions

    func refreshPermissions() {
        hasFullDiskAccess = FullDiskAccess.isGranted()
        diskStatus = DiskStatus.current()
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(FullDiskAccess.settingsURL)
    }

    // MARK: Scanning

    func scan() async {
        guard phase == .idle else { return }
        phase = .scanning
        defer { phase = .idle }

        let context = await makeContext()
        let result = await engine.scan(context: context)
        report = result
        selection = Set(result.items.filter { $0.confidence == .high }.map(\.id))
        diskStatus = DiskStatus.current()
    }

    func makeContext() async -> ScanContext {
        let home = self.home
        let running = AppDiscovery.runningBundleIDs()
        let window = TimeInterval(recentActivityDays) * 24 * 60 * 60
        let policy = self.policy
        return await Task.detached(priority: .userInitiated) {
            let index = AppDiscovery.buildIndex(home: home, runningBundleIDs: running)
            return ScanContext(
                home: home,
                installedApps: index,
                runningBundleIDs: running,
                recentActivityWindow: window,
                policy: policy
            )
        }.value
    }

    // MARK: Items and selection

    func visibleItems(in category: CleanupCategory) -> [CleanableItem] {
        guard let report else { return [] }
        return report.items(in: category).filter { showLowConfidence || $0.confidence != .low }
    }

    func totalSize(in category: CleanupCategory) -> Int64 {
        visibleItems(in: category).reduce(0) { $0 + $1.sizeInBytes }
    }

    func selectedItems(in category: CleanupCategory? = nil) -> [CleanableItem] {
        guard let report else { return [] }
        return report.items.filter { item in
            selection.contains(item.id)
                && (category == nil || item.category == category)
                && (showLowConfidence || item.confidence != .low)
        }
    }

    func selectedSize(in category: CleanupCategory? = nil) -> Int64 {
        selectedItems(in: category).reduce(0) { $0 + $1.sizeInBytes }
    }

    func isSelected(_ item: CleanableItem) -> Bool {
        selection.contains(item.id)
    }

    func setSelected(_ selected: Bool, for items: [CleanableItem]) {
        for item in items {
            if selected { selection.insert(item.id) } else { selection.remove(item.id) }
        }
    }

    func binding(for item: CleanableItem) -> Binding<Bool> {
        Binding(
            get: { self.selection.contains(item.id) },
            set: { self.setSelected($0, for: [item]) }
        )
    }

    func selectRecommended(in category: CleanupCategory) {
        let items = visibleItems(in: category)
        setSelected(false, for: items)
        setSelected(true, for: items.filter { $0.confidence == .high })
    }

    // MARK: Cleaning

    func clean(_ items: [CleanableItem]) async {
        guard phase == .idle, !items.isEmpty else { return }
        phase = .cleaning
        defer { phase = .idle }

        let outcome = await cleaner.moveToTrash(items)
        let movedPaths = Set(outcome.record.items.map(\.id))
        report = report?.removing(paths: movedPaths)
        selection.subtract(movedPaths)
        lastOutcome = outcome
        diskStatus = DiskStatus.current()
        await reloadHistory()
    }

    func cleanSelection(in category: CleanupCategory? = nil) async {
        await clean(selectedItems(in: category))
    }

    // MARK: History

    func reloadHistory() async {
        history = await historyStore.all()
    }

    func restore(_ record: CleanupRecord) async {
        let result = await cleaner.restore(record)
        await reloadHistory()
        diskStatus = DiskStatus.current()
        if !result.failures.isEmpty {
            errorMessage = "Some items couldn't be put back:\n"
                + result.failures.map { "• \($0.url.lastPathComponent): \($0.message)" }.joined(separator: "\n")
        }
    }

    func clearHistory() async {
        await historyStore.clear()
        await reloadHistory()
    }

    // MARK: Uninstaller

    func loadUserApps() async {
        guard !isLoadingApps else { return }
        isLoadingApps = true
        defer { isLoadingApps = false }
        let home = self.home
        userApps = await Task.detached(priority: .userInitiated) {
            AppDiscovery.userApplications(home: home)
        }.value
    }

    func uninstallPlan(for app: InstalledApp) async throws -> UninstallPlan {
        let context = await makeContext()
        return try await Task.detached(priority: .userInitiated) {
            try AppUninstaller().plan(for: app, context: context)
        }.value
    }

    func uninstall(_ items: [CleanableItem]) async {
        await clean(items)
        await loadUserApps()
    }

    // MARK: Helpers

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func displayPath(_ item: CleanableItem) -> String {
        item.displayPath(home: home)
    }
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "Unknown" }
        return date.formatted(.relative(presentation: .named))
    }
}
