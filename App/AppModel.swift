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
    var volumeName = AppModel.startupVolumeName()
    var userApps: [InstalledApp] = []
    var isLoadingApps = false

    var showLowConfidence: Bool {
        didSet { UserDefaults.standard.set(showLowConfidence, forKey: Keys.showLowConfidence) }
    }

    var recentActivityDays: Int {
        didSet { UserDefaults.standard.set(recentActivityDays, forKey: Keys.recentActivityDays) }
    }

    let home = FileManager.default.homeDirectoryForCurrentUser
    /// Large & Old Files, Duplicates and the Disk Map.
    let findSpace: FindSpaceModel
    /// Scheduled cleans, the leftovers watcher, alerts and the menu bar.
    let automation: AutomationSettings
    /// The one-time Pro unlock.
    let pro: ProStore
    @ObservationIgnored private(set) var background: BackgroundServices?
    let crashReports: CrashReporter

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
        findSpace = FindSpaceModel(home: FileManager.default.homeDirectoryForCurrentUser)
        automation = AutomationSettings()
        pro = ProStore()
        crashReports = CrashReporter()
        historyStore = HistoryStore(fileURL: HistoryStore.defaultFileURL())
        cleaner = Cleaner(policy: policy, history: historyStore)
        diskStatus = DiskStatus.current()
        Task { await reloadHistory() }
        let services = BackgroundServices(model: self)
        background = services
        Task {
            services.start()
            crashReports.start()
            await pro.revalidateIfNeeded()
        }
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

    /// Items hidden because they need a closer look and "show them" is off.
    func hiddenLowConfidenceCount(in category: CleanupCategory) -> Int {
        guard let report, !showLowConfidence else { return 0 }
        return report.items(in: category).filter { $0.confidence == .low }.count
    }

    /// The biggest visible items across every category.
    func largestItems(limit: Int) -> [CleanableItem] {
        guard let report else { return [] }
        return Array(
            report.items
                .filter { showLowConfidence || $0.confidence != .low }
                .sorted { $0.sizeInBytes > $1.sizeInBytes }
                .prefix(limit)
        )
    }

    /// Where "Review items" goes: the first category with something in it.
    func firstCategoryWithItems() -> CleanupCategory {
        CleanupCategory.cleanupCategories.first { !visibleItems(in: $0).isEmpty } ?? .appLeftovers
    }

    var lastScanDate: Date? { report?.finishedAt }

    func selectRecommended(in category: CleanupCategory) {
        let items = visibleItems(in: category)
        setSelected(false, for: items)
        setSelected(true, for: items.filter { $0.confidence == .high })
    }

    // MARK: Cleaning

    /// Moves items to the Trash. With `showResult`, the result sheet opens afterwards.
    @discardableResult
    func clean(_ items: [CleanableItem], showResult: Bool = true) async -> CleanupOutcome? {
        guard phase == .idle, !items.isEmpty else { return nil }
        phase = .cleaning
        defer { phase = .idle }

        let outcome = await cleaner.moveToTrash(items)
        let movedPaths = Set(outcome.record.items.map(\.id))
        report = report?.removing(paths: movedPaths)
        selection.subtract(movedPaths)
        findSpace.remove(paths: movedPaths)
        if showResult { lastOutcome = outcome }
        diskStatus = DiskStatus.current()
        await reloadHistory()
        return outcome
    }

    /// Scans the given categories and moves only the items marked Safe to the Trash. Returns the bytes freed.
    func autoClean(categories: Set<CleanupCategory>) async -> Int64 {
        guard phase == .idle, !categories.isEmpty else { return 0 }
        phase = .scanning
        let context = await makeContext()
        let found = await engine.scan(context: context, categories: categories)
        phase = .idle
        let safe = found.items.filter { $0.confidence == .high }
        return await clean(safe, showResult: false)?.freedBytes ?? 0
    }

    /// Everything marked Safe in the last scan.
    var safeItems: [CleanableItem] {
        report?.items.filter { $0.confidence == .high } ?? []
    }

    // MARK: Navigation

    /// A page another part of the app asked the main window to show.
    var requestedPage: SidebarItem?
    /// Opens the main window. Set by the views that can reach SwiftUI's openWindow action.
    @ObservationIgnored var openMainWindow: (() -> Void)?

    func showPage(_ page: SidebarItem, rescan: Bool = false) {
        openMainWindow?()
        NSApp.activate(ignoringOtherApps: true)
        requestedPage = page
        if rescan { Task { await scan() } }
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

    func displayPath(_ url: URL) -> String {
        let homePath = home.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }

    func openTrash() {
        NSWorkspace.shared.open(home.appendingPathComponent(".Trash"))
    }

    nonisolated private static func startupVolumeName() -> String {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey])
        return values?.volumeName ?? "Macintosh HD"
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

    /// "18.7 GB" as ("18.7", "GB"), so the number and unit can be styled apart.
    static func bytesParts(_ value: Int64) -> (number: String, unit: String) {
        let text = bytes(value)
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" })
        guard parts.count == 2 else { return (text, "") }
        return (String(parts[0]), String(parts[1]))
    }

    /// "1 item", "48 items".
    static func count(_ value: Int, _ noun: String, plural: String? = nil) -> String {
        "\(value.formatted()) \(value == 1 ? noun : (plural ?? noun + "s"))"
    }

    /// "today at 9:12 PM", "yesterday at 6:40 PM", "on Dec 4 at 6:40 PM".
    static func dayAndTime(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today at \(time)" }
        if calendar.isDateInYesterday(date) { return "yesterday at \(time)" }
        return "on \(date.formatted(.dateTime.month(.abbreviated).day())) at \(time)"
    }

    /// "Today · 9:12 PM", "Dec 4 · 6:40 PM".
    static func timelineStamp(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today · \(time)" }
        if calendar.isDateInYesterday(date) { return "Yesterday · \(time)" }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return "\(date.formatted(.dateTime.month(.abbreviated).day())) · \(time)"
        }
        return "\(date.formatted(.dateTime.month(.abbreviated).day().year())) · \(time)"
    }
}
