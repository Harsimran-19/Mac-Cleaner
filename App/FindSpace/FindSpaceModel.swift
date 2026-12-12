import AppKit
import CleanerKit
import Observation
import SwiftUI

/// State for the Find Space tools: Large & Old Files, Duplicates and the Disk Map.
/// Each tool scans on its own, in the background, and can be cancelled by starting it again.
@MainActor
@Observable
final class FindSpaceModel {
    enum Status: Equatable {
        case idle
        case scanning(progress: Int64)
        case done
    }

    enum MapRoot: String, CaseIterable, Identifiable {
        case home
        case wholeDisk

        var id: String { rawValue }
        var title: String { self == .home ? "Home" : "Whole disk" }
    }

    // MARK: Large & Old Files

    var largeFiles: [CleanableItem]?
    var largeStatus: Status = .idle
    var largeSelection: Set<String> = []
    var largeMinimumSize: Int64 = 500_000_000
    /// 0 means "any time".
    var largeUnusedMonths = 6
    var largeKind: FileKind?
    var largeSearch = ""

    static let sizeChoices: [Int64] = [100_000_000, 250_000_000, 500_000_000, 1_000_000_000, 5_000_000_000]
    static let ageChoices = [0, 1, 3, 6, 12, 24]

    // MARK: Duplicates

    var duplicateGroups: [DuplicateGroup]?
    var duplicateStatus: Status = .idle
    var duplicateSelection: Set<String> = []
    /// The copy the user chose to keep instead, by group.
    var keeperOverrides: [String: String] = [:]
    var keeperRule: KeeperRule = .mainFolders

    var similarGroups: [SimilarPhotoGroup]?
    var similarStatus: Status = .idle
    var similarSelection: Set<String> = []
    var similarKeeperOverrides: [String: String] = [:]
    var similarity: PhotoSimilarity = .verySimilar
    var duplicateSearch = ""

    // MARK: Disk Map

    var mapRoot: MapRoot = .home
    var diskMap: DiskNode?
    var mapStatus: Status = .idle
    /// The folder being looked at, from the root down.
    var mapPath: [DiskNode] = []
    var mapSelection: String?

    let home: URL
    private let policy: SafetyPolicy
    private var cancellers: [String: () -> Void] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        policy = SafetyPolicy(home: home)
    }

    // MARK: Running scans

    /// Runs `work` off the main thread. Starting the same job again cancels the previous run.
    private func run<T: Sendable>(_ key: String, _ work: @escaping @Sendable () -> T, done: @escaping (T) -> Void) {
        cancellers[key]?()
        let task = Task.detached(priority: .userInitiated, operation: work)
        cancellers[key] = { task.cancel() }
        Task {
            let value = await task.value
            guard !task.isCancelled else { return }
            done(value)
        }
    }

    func cancelAll() {
        cancellers.values.forEach { $0() }
        cancellers.removeAll()
    }

    func scanLargeFiles() {
        largeStatus = .scanning(progress: 0)
        let finder = LargeFileFinder(
            minimumSize: largeMinimumSize,
            unusedFor: largeUnusedMonths == 0 ? nil : TimeInterval(largeUnusedMonths) * 30.4 * 86_400
        )
        let home = self.home
        let policy = self.policy
        let report = progressReporter { $0.largeStatus = .scanning(progress: $1) }
        run("large", {
            finder.find(in: PersonalFolders.defaultRoots(home: home), home: home, policy: policy) { report(Int64($0)) }
        }, done: { [weak self] items in
            guard let self else { return }
            largeFiles = items
            largeSelection = largeSelection.intersection(items.map(\.id))
            largeStatus = .done
        })
    }

    func scanDuplicates() {
        duplicateStatus = .scanning(progress: 0)
        let finder = DuplicateFinder(keeperRule: keeperRule)
        let home = self.home
        let policy = self.policy
        let report = progressReporter { $0.duplicateStatus = .scanning(progress: $1) }
        run("duplicates", {
            finder.find(in: PersonalFolders.defaultRoots(home: home), home: home, policy: policy) { report(Int64($0)) }
        }, done: { [weak self] groups in
            guard let self else { return }
            duplicateGroups = groups
            keeperOverrides = [:]
            duplicateSelection = Set(groups.flatMap { $0.extraCopies.map(\.id) })
            duplicateStatus = .done
        })
    }

    func scanSimilarPhotos() {
        similarStatus = .scanning(progress: 0)
        let finder = SimilarPhotoFinder(similarity: similarity)
        let home = self.home
        let policy = self.policy
        let report = progressReporter { $0.similarStatus = .scanning(progress: $1) }
        run("similar", {
            finder.find(in: PersonalFolders.defaultRoots(home: home), home: home, policy: policy) { report(Int64($0)) }
        }, done: { [weak self] groups in
            guard let self else { return }
            similarGroups = groups
            similarKeeperOverrides = [:]
            similarSelection = Set(groups.flatMap { $0.others.map(\.id) })
            similarStatus = .done
        })
    }

    func scanDiskMap() {
        mapStatus = .scanning(progress: 0)
        let root = mapRoot == .home ? home : DiskMapScanner.wholeDiskRoot
        let report = progressReporter { $0.mapStatus = .scanning(progress: $1) }
        run("map", {
            DiskMapScanner().scan(root) { report($0) }
        }, done: { [weak self] map in
            guard let self else { return }
            diskMap = map
            mapPath = [map]
            mapSelection = map.children.first?.id
            mapStatus = .done
        })
    }

    /// A thread-safe callback that updates the model on the main thread, at most a few times a second.
    private func progressReporter(_ apply: @escaping @MainActor (FindSpaceModel, Int64) -> Void) -> @Sendable (Int64) -> Void {
        let gate = ProgressGate()
        return { [weak self] value in
            guard gate.shouldReport() else { return }
            Task { @MainActor in
                guard let self else { return }
                apply(self, value)
            }
        }
    }

    // MARK: Large files

    var visibleLargeFiles: [CleanableItem] {
        let query = largeSearch.trimmingCharacters(in: .whitespaces)
        return (largeFiles ?? []).filter { item in
            (largeKind == nil || (item.kind ?? .other) == largeKind)
                && (query.isEmpty || item.name.localizedCaseInsensitiveContains(query))
        }
    }

    var selectedLargeFiles: [CleanableItem] {
        (largeFiles ?? []).filter { largeSelection.contains($0.id) }
    }

    // MARK: Duplicates

    /// The files of a group with the one to keep first, honouring the user's choice.
    func files(of group: DuplicateGroup) -> [CleanableItem] {
        guard let keeperID = keeperOverrides[group.id],
              let keeper = group.files.first(where: { $0.id == keeperID }) else { return group.files }
        return [keeper] + group.files.filter { $0.id != keeperID }
    }

    func keep(_ item: CleanableItem, in group: DuplicateGroup) {
        keeperOverrides[group.id] = item.id
        for file in group.files {
            if file.id == item.id { duplicateSelection.remove(file.id) } else { duplicateSelection.insert(file.id) }
        }
    }

    func photos(of group: SimilarPhotoGroup) -> [CleanableItem] {
        guard let keeperID = similarKeeperOverrides[group.id],
              let keeper = group.photos.first(where: { $0.id == keeperID }) else { return group.photos }
        return [keeper] + group.photos.filter { $0.id != keeperID }
    }

    func keep(_ photo: CleanableItem, in group: SimilarPhotoGroup) {
        similarKeeperOverrides[group.id] = photo.id
        similarSelection.remove(photo.id)
    }

    var visibleDuplicateGroups: [DuplicateGroup] {
        let query = duplicateSearch.trimmingCharacters(in: .whitespaces)
        return (duplicateGroups ?? []).filter { group in
            query.isEmpty || group.files.contains { $0.name.localizedCaseInsensitiveContains(query) }
        }
    }

    /// Selected copies, never including the copy each group keeps.
    var selectedDuplicates: [CleanableItem] {
        (duplicateGroups ?? []).flatMap { group in
            files(of: group).dropFirst().filter { duplicateSelection.contains($0.id) }
        }
    }

    var selectedSimilarPhotos: [CleanableItem] {
        (similarGroups ?? []).flatMap { group in
            photos(of: group).dropFirst().filter { similarSelection.contains($0.id) }
        }
    }

    var duplicateReclaimable: Int64 {
        (duplicateGroups ?? []).reduce(0) { $0 + $1.reclaimableBytes }
    }

    var similarReclaimable: Int64 {
        (similarGroups ?? []).reduce(0) { $0 + $1.reclaimableBytes }
    }

    // MARK: Disk map

    var mapFolder: DiskNode? { mapPath.last }

    var selectedMapNode: DiskNode? {
        guard let folder = mapFolder else { return nil }
        return folder.children.first { $0.id == mapSelection } ?? folder
    }

    func open(_ node: DiskNode) {
        guard node.isDirectory, !node.children.isEmpty else {
            mapSelection = node.id
            return
        }
        mapPath.append(node)
        mapSelection = node.children.first?.id
    }

    func goUp(to index: Int) {
        guard mapPath.indices.contains(index) else { return }
        let child = mapPath.count > index + 1 ? mapPath[index + 1].id : nil
        mapPath.removeLast(mapPath.count - index - 1)
        mapSelection = child ?? mapPath.last?.children.first?.id
    }

    // MARK: After cleaning

    /// Drops files that were moved to the Trash from every list.
    func remove(paths: Set<String>) {
        guard !paths.isEmpty else { return }
        largeFiles = largeFiles?.filter { !paths.contains($0.id) }
        largeSelection.subtract(paths)
        duplicateGroups = duplicateGroups?.compactMap { group in
            let remaining = group.files.filter { !paths.contains($0.id) }
            guard remaining.count > 1 else { return nil }
            return DuplicateGroup(
                id: group.id,
                files: remaining,
                sizePerCopy: group.sizePerCopy,
                reclaimableBytes: remaining.dropFirst().reduce(0) { $0 + $1.sizeInBytes }
            )
        }
        duplicateSelection.subtract(paths)
        similarGroups = similarGroups?.compactMap { group in
            let remaining = group.photos.filter { !paths.contains($0.id) }
            guard remaining.count > 1 else { return nil }
            return SimilarPhotoGroup(photos: remaining, timeSpan: group.timeSpan)
        }
        similarSelection.subtract(paths)
    }
}

/// Lets progress through about five times a second, from any thread.
final class ProgressGate: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast

    func shouldReport() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        guard now.timeIntervalSince(last) > 0.2 else { return false }
        last = now
        return true
    }
}

extension AppModel {
    /// Moves personal files to the Trash and drops them from the Find Space lists.
    func trashFound(_ items: [CleanableItem]) async {
        await clean(items)
        let moved = Set(lastOutcome?.record.items.map(\.id) ?? [])
        findSpace.remove(paths: moved)
    }
}
