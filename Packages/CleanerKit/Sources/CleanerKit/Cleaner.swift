import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Moves one item to the Trash and returns where it ended up.
public protocol Trasher: Sendable {
    func trash(_ url: URL) async throws -> URL?
}

/// Uses the real Trash, so everything can be put back until the user empties it.
public struct SystemTrasher: Trasher {
    public init() {}

    public func trash(_ url: URL) async throws -> URL? {
        do {
            var resulting: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
            return resulting as URL?
        } catch let error as CocoaError where error.code == .fileWriteNoPermission && url.pathExtension == "app" {
            #if canImport(AppKit)
            // Apps installed by an installer package are often owned by root.
            // NSWorkspace asks for an administrator password like Finder does.
            return try await Self.recycleWithWorkspace(url)
            #else
            throw error
            #endif
        }
    }

    #if canImport(AppKit)
    private static func recycleWithWorkspace(_ url: URL) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.main.async {
                NSWorkspace.shared.recycle([url]) { newURLs, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: newURLs[url])
                    }
                }
            }
        }
    }
    #endif
}

public struct TrashedItem: Codable, Sendable, Identifiable, Hashable {
    public var id: String { originalURL.path }
    public let originalURL: URL
    public let trashedURL: URL?
    public let sizeInBytes: Int64
    public let ownerName: String
    public let category: CleanupCategory
    public var restored: Bool

    public init(originalURL: URL, trashedURL: URL?, sizeInBytes: Int64, ownerName: String, category: CleanupCategory, restored: Bool = false) {
        self.originalURL = originalURL
        self.trashedURL = trashedURL
        self.sizeInBytes = sizeInBytes
        self.ownerName = ownerName
        self.category = category
        self.restored = restored
    }

    /// Whether the item can still be put back from the Trash.
    public var canRestore: Bool {
        guard !restored, let trashedURL else { return false }
        return FS.exists(trashedURL) && !FS.exists(originalURL)
    }
}

public struct CleanupRecord: Codable, Sendable, Identifiable, Hashable {
    public let id: UUID
    public let date: Date
    public var items: [TrashedItem]

    public init(id: UUID = UUID(), date: Date = Date(), items: [TrashedItem]) {
        self.id = id
        self.date = date
        self.items = items
    }

    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.sizeInBytes } }
    public var restorableCount: Int { items.filter(\.canRestore).count }
}

public struct CleanupFailure: Sendable, Identifiable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let message: String
}

public struct CleanupOutcome: Sendable, Identifiable {
    public let id = UUID()
    public let record: CleanupRecord
    public let failures: [CleanupFailure]

    public var movedCount: Int { record.items.count }
    public var freedBytes: Int64 { record.totalBytes }
}

/// Moves items to the Trash, records what moved, and puts items back.
public actor Cleaner {
    private let policy: SafetyPolicy
    private let trasher: any Trasher
    private let history: HistoryStore

    public init(policy: SafetyPolicy, trasher: any Trasher = SystemTrasher(), history: HistoryStore) {
        self.policy = policy
        self.trasher = trasher
        self.history = history
    }

    public func moveToTrash(_ items: [CleanableItem]) async -> CleanupOutcome {
        var moved: [TrashedItem] = []
        var failures: [CleanupFailure] = []

        for item in Self.removingNested(items) {
            do {
                try policy.check(item.url, category: item.category)
                guard FS.exists(item.url) else {
                    failures.append(CleanupFailure(url: item.url, message: "It no longer exists."))
                    continue
                }
                let trashedURL = try await trasher.trash(item.url)
                moved.append(TrashedItem(
                    originalURL: item.url,
                    trashedURL: trashedURL,
                    sizeInBytes: item.sizeInBytes,
                    ownerName: item.ownerName,
                    category: item.category
                ))
            } catch {
                failures.append(CleanupFailure(url: item.url, message: Self.describe(error)))
            }
        }

        let record = CleanupRecord(items: moved)
        if !moved.isEmpty {
            await history.append(record)
        }
        return CleanupOutcome(record: record, failures: failures)
    }

    /// Moves every restorable item of a record back to where it was.
    public func restore(_ record: CleanupRecord) async -> (record: CleanupRecord, failures: [CleanupFailure]) {
        var updated = record
        var failures: [CleanupFailure] = []
        let fileManager = FileManager.default

        for index in updated.items.indices {
            let item = updated.items[index]
            guard !item.restored, let trashedURL = item.trashedURL else { continue }
            do {
                guard FS.exists(trashedURL) else {
                    failures.append(CleanupFailure(url: item.originalURL, message: "It is no longer in the Trash."))
                    continue
                }
                guard !FS.exists(item.originalURL) else {
                    failures.append(CleanupFailure(url: item.originalURL, message: "Something else is already at that location."))
                    continue
                }
                try fileManager.createDirectory(
                    at: item.originalURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try fileManager.moveItem(at: trashedURL, to: item.originalURL)
                updated.items[index].restored = true
            } catch {
                failures.append(CleanupFailure(url: item.originalURL, message: Self.describe(error)))
            }
        }
        await history.update(updated)
        return (updated, failures)
    }

    /// Drops items inside another selected folder, which goes to the Trash with its parent.
    static func removingNested(_ items: [CleanableItem]) -> [CleanableItem] {
        let paths = Set(items.map { $0.url.standardizedFileURL.path })
        var seen = Set<String>()
        return items.filter { item in
            let path = item.url.standardizedFileURL.path
            guard seen.insert(path).inserted else { return false }
            return !paths.contains { $0 != path && path.hasPrefix($0 + "/") }
        }
    }

    static func describe(_ error: Error) -> String {
        if let violation = error as? SafetyPolicy.Violation {
            return violation.localizedDescription
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           [CocoaError.fileWriteNoPermission.rawValue, CocoaError.fileReadNoPermission.rawValue].contains(nsError.code) {
            return "macOS didn't allow it. Turn on Full Disk Access for Mac Cleaner, or quit the app that owns it, then try again."
        }
        return nsError.localizedDescription
    }
}

/// Keeps a list of past cleanups on disk so they can be undone.
public actor HistoryStore {
    private let fileURL: URL
    private var records: [CleanupRecord]
    private let limit = 100

    public init(fileURL: URL) {
        self.fileURL = fileURL
        records = Self.load(from: fileURL)
    }

    public static func defaultFileURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let folder = Bundle.main.bundleIdentifier ?? "MacCleaner"
        return support.appendingPathComponent(folder).appendingPathComponent("History.json")
    }

    public func all() -> [CleanupRecord] { records }

    public func append(_ record: CleanupRecord) {
        records.insert(record, at: 0)
        if records.count > limit { records.removeLast(records.count - limit) }
        persist()
    }

    public func update(_ record: CleanupRecord) {
        guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
        records[index] = record
        persist()
    }

    public func clear() {
        records.removeAll()
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(records).write(to: fileURL, options: .atomic)
        } catch {
            // History is a convenience; a failed write must never block cleaning.
        }
    }

    private static func load(from url: URL) -> [CleanupRecord] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CleanupRecord].self, from: data)) ?? []
    }
}
