import AppKit
import CleanerKit
import Observation
import ServiceManagement
import SwiftUI
import UserNotifications

/// Settings for everything that runs in the background, saved in UserDefaults.
@MainActor
@Observable
final class AutomationSettings {
    enum Frequency: String, CaseIterable, Identifiable {
        case daily
        case weekly
        case monthly

        var id: String { rawValue }
        var title: String {
            switch self {
            case .daily: return "day"
            case .weekly: return "week"
            case .monthly: return "month"
            }
        }
    }

    struct AutoCleanRun: Codable, Hashable, Identifiable {
        var id: Date { date }
        let date: Date
        let bytes: Int64
        /// Set when the run happened later than planned, for example because the Mac was asleep.
        let plannedDate: Date?
    }

    /// Categories a scheduled clean may touch. Only items marked Safe are ever removed.
    static let schedulableCategories: [CleanupCategory] = [.caches, .logs, .developer, .installers, .appLeftovers, .mailAttachments]

    var autoCleanEnabled: Bool { didSet { save(autoCleanEnabled, "autoCleanEnabled") } }
    var frequency: Frequency { didSet { save(frequency.rawValue, "autoCleanFrequency") } }
    /// 1 is Sunday, as in Calendar.
    var weekday: Int { didSet { save(weekday, "autoCleanWeekday") } }
    var hour: Int { didSet { save(hour, "autoCleanHour") } }
    var categories: Set<CleanupCategory> { didSet { save(categories.map(\.rawValue), "autoCleanCategories") } }
    var lastAutoClean: Date? { didSet { save(lastAutoClean, "lastAutoClean") } }
    var autoCleanRuns: [AutoCleanRun] {
        didSet { save(try? JSONEncoder().encode(autoCleanRuns), "autoCleanRuns") }
    }

    var watcherEnabled: Bool { didSet { save(watcherEnabled, "watcherEnabled") } }
    var lowStorageAlerts: Bool { didSet { save(lowStorageAlerts, "lowStorageAlerts") } }
    var lowStorageThresholdGB: Int { didSet { save(lowStorageThresholdGB, "lowStorageThresholdGB") } }
    var showInMenuBar: Bool { didSet { save(showInMenuBar, "showInMenuBar") } }
    var lastLowStorageAlert: Date? { didSet { save(lastLowStorageAlert, "lastLowStorageAlert") } }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            "autoCleanFrequency": Frequency.weekly.rawValue,
            "autoCleanWeekday": 1,
            "autoCleanHour": 10,
            "autoCleanCategories": [CleanupCategory.caches, .logs, .developer, .installers].map(\.rawValue),
            "watcherEnabled": true,
            "lowStorageAlerts": true,
            "lowStorageThresholdGB": 20,
            "showInMenuBar": true
        ])
        autoCleanEnabled = defaults.bool(forKey: "autoCleanEnabled")
        frequency = Frequency(rawValue: defaults.string(forKey: "autoCleanFrequency") ?? "") ?? .weekly
        weekday = defaults.integer(forKey: "autoCleanWeekday")
        hour = defaults.integer(forKey: "autoCleanHour")
        categories = Set((defaults.stringArray(forKey: "autoCleanCategories") ?? []).compactMap(CleanupCategory.init(rawValue:)))
        lastAutoClean = defaults.object(forKey: "lastAutoClean") as? Date
        autoCleanRuns = (defaults.data(forKey: "autoCleanRuns")).flatMap { try? JSONDecoder().decode([AutoCleanRun].self, from: $0) } ?? []
        watcherEnabled = defaults.bool(forKey: "watcherEnabled")
        lowStorageAlerts = defaults.bool(forKey: "lowStorageAlerts")
        lowStorageThresholdGB = defaults.integer(forKey: "lowStorageThresholdGB")
        showInMenuBar = defaults.bool(forKey: "showInMenuBar")
        lastLowStorageAlert = defaults.object(forKey: "lastLowStorageAlert") as? Date
    }

    private func save(_ value: Any?, _ key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }

    var lowStorageThresholdBytes: Int64 { Int64(lowStorageThresholdGB) * 1_000_000_000 }

    /// When the next scheduled clean is due, counted from the last one.
    func nextAutoClean(after reference: Date? = nil) -> Date? {
        guard autoCleanEnabled else { return nil }
        var components = DateComponents()
        components.hour = hour
        components.minute = 0
        switch frequency {
        case .daily: break
        case .weekly: components.weekday = weekday
        case .monthly: components.day = 1
        }
        let start = reference ?? lastAutoClean ?? Date().addingTimeInterval(-60)
        return Calendar.current.nextDate(after: start, matching: components, matchingPolicy: .nextTime)
    }

    func recordAutoClean(bytes: Int64, planned: Date, at date: Date = Date()) {
        lastAutoClean = date
        let late = date.timeIntervalSince(planned) > 30 * 60 ? planned : nil
        autoCleanRuns = Array(([AutoCleanRun(date: date, bytes: bytes, plannedDate: late)] + autoCleanRuns).prefix(12))
    }
}

/// Opening Mac Cleaner when the user logs in, so background features keep working.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Posts local notifications. Nothing is ever sent off the Mac.
enum Notifier {
    static func post(id: String, title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}

/// Runs the background features while Mac Cleaner is open, including when only its menu bar item is.
@MainActor
final class BackgroundServices {
    private unowned let model: AppModel
    private var timer: Timer?
    private var watcher: AppFolderWatcher?
    private var knownApps: [String: InstalledApp] = [:]
    private var pendingCheck: Task<Void, Never>?
    let leftoversPanel = LeftoversPanelController()

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        restartWatcher()
        tick()
    }

    /// Checks free space and whether a scheduled clean is due.
    func tick() {
        model.diskStatus = DiskStatus.current()
        checkLowStorage()
        Task { await runScheduledCleanIfDue() }
    }

    // MARK: Low storage

    private func checkLowStorage() {
        let settings = model.automation
        guard settings.lowStorageAlerts, let disk = model.diskStatus else { return }
        guard disk.availableBytes < settings.lowStorageThresholdBytes else {
            // Back above the limit: the next drop may alert again.
            settings.lastLowStorageAlert = nil
            return
        }
        if let last = settings.lastLowStorageAlert, Date().timeIntervalSince(last) < 24 * 60 * 60 { return }
        settings.lastLowStorageAlert = Date()
        Notifier.post(
            id: "low-storage",
            title: "Your Mac is almost full",
            body: "Only \(Format.bytes(disk.availableBytes)) is free. Open Mac Cleaner to see what you can safely remove."
        )
    }

    // MARK: Scheduled cleans

    func runScheduledCleanIfDue(now: Date = Date()) async {
        let settings = model.automation
        guard model.pro.isUnlocked, let due = settings.nextAutoClean(), due <= now, model.phase == .idle else { return }
        let freed = await model.autoClean(categories: settings.categories)
        settings.recordAutoClean(bytes: freed, planned: due, at: Date())
        if freed > 0 {
            Notifier.post(
                id: "auto-clean",
                title: "Mac Cleaner freed \(Format.bytes(freed))",
                body: "Only items marked Safe went to the Trash. You can put them back from History."
            )
        }
    }

    // MARK: Leftovers watcher

    func restartWatcher() {
        watcher = nil
        guard model.automation.watcherEnabled, model.pro.isUnlocked else { return }
        let home = model.home
        Task {
            let apps = await Task.detached(priority: .utility) { AppDiscovery.userApplications(home: home) }.value
            knownApps = Dictionary(apps.map { ($0.bundleIdentifier.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
            watcher = AppFolderWatcher(folders: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]) { [weak self] in
                Task { @MainActor in self?.appFoldersChanged() }
            }
        }
    }

    private func appFoldersChanged() {
        // Wait a little: updaters remove an app for a moment before putting the new version back.
        pendingCheck?.cancel()
        pendingCheck = Task {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            await checkForRemovedApps()
        }
    }

    private func checkForRemovedApps() async {
        let home = model.home
        let apps = await Task.detached(priority: .utility) { AppDiscovery.userApplications(home: home) }.value
        let current = Dictionary(apps.map { ($0.bundleIdentifier.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let removed = knownApps.filter { current[$0.key] == nil }.map(\.value)
        knownApps = current
        guard let app = removed.first else { return }

        let context = await model.makeContext()
        // Still installed somewhere else, such as an external drive: nothing is left over.
        guard !context.installedApps.apps.contains(where: { $0.bundleIdentifier.lowercased() == app.bundleIdentifier.lowercased() }) else { return }
        guard let plan = try? await Task.detached(priority: .userInitiated, operation: { try AppUninstaller().plan(for: app, context: context) }).value else { return }
        let leftovers = plan.relatedItems.filter { $0.sizeInBytes > 0 || $0.locationLabel.contains("Login") }
        guard !leftovers.isEmpty else { return }

        let trash = home.appendingPathComponent(".Trash").appendingPathComponent(app.url.lastPathComponent)
        leftoversPanel.show(app: app, wentToTrash: FileManager.default.fileExists(atPath: trash.path), leftovers: leftovers, model: model)
    }
}

/// Calls back when the contents of any of a few folders change.
final class AppFolderWatcher {
    private var sources: [DispatchSourceFileSystemObject] = []

    init(folders: [URL], onChange: @escaping @Sendable () -> Void) {
        for folder in folders {
            let descriptor = open(folder.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .delete, .rename],
                queue: .global(qos: .utility)
            )
            source.setEventHandler { onChange() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            sources.append(source)
        }
    }

    deinit {
        sources.forEach { $0.cancel() }
    }
}
