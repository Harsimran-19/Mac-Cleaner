import Foundation

/// Finds big files in the user's own folders that haven't been opened in a while.
/// The results are personal files, so none of them is ever selected automatically.
public struct LargeFileFinder: Sendable {
    /// Files smaller than this are left out.
    public var minimumSize: Int64
    /// Only files not opened for at least this long. `nil` lists every large file.
    public var unusedFor: TimeInterval?
    /// Look up when each file was last opened in Spotlight. Tests turn this off.
    public var useSpotlight: Bool

    public static let sixMonths: TimeInterval = 182 * 86_400

    public init(minimumSize: Int64 = 500_000_000, unusedFor: TimeInterval? = LargeFileFinder.sixMonths, useSpotlight: Bool = true) {
        self.minimumSize = minimumSize
        self.unusedFor = unusedFor
        self.useSpotlight = useSpotlight
    }

    /// Returns the matching files, biggest first.
    public func find(
        in roots: [URL],
        home: URL,
        policy: SafetyPolicy,
        now: Date = Date(),
        progress: (@Sendable (Int) -> Void)? = nil
    ) -> [CleanableItem] {
        let walker = PersonalFileWalker(
            roots: roots,
            policy: policy,
            category: .largeFiles,
            keys: [.fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
                   .contentModificationDateKey, .addedToDirectoryDateKey]
        )
        var items: [CleanableItem] = []

        walker.walk(progress: progress) { url, values, isPackage in
            // Cheap check first: the logical size of a file is never smaller than what we need for a package.
            if !isPackage, Int64(values.fileSize ?? 0) < minimumSize { return true }
            let size = isPackage
                ? DiskUsage.allocatedSize(of: url)
                : Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
            guard size >= minimumSize else { return true }

            let lastUsed = LastUsed.bestDate(of: url, values: values, useSpotlight: useSpotlight)
            if let unusedFor, let lastUsed, now.timeIntervalSince(lastUsed) < unusedFor { return true }

            let kind = FileKind.of(url)
            items.append(CleanableItem(
                url: url,
                category: .largeFiles,
                locationLabel: url.folderLabel(home: home),
                ownerName: url.lastPathComponent,
                ownerIdentifier: nil,
                sizeInBytes: size,
                lastModified: values.contentModificationDate,
                confidence: .low,
                reason: Self.reason(lastUsed: lastUsed, now: now),
                lastUsed: lastUsed,
                kind: kind
            ))
            return true
        }
        return items.sorted { $0.sizeInBytes > $1.sizeInBytes }
    }

    static func reason(lastUsed: Date?, now: Date) -> String {
        guard let lastUsed else {
            return "macOS has no record of this file being opened. It's your own file, so check it before removing."
        }
        return "You last opened or changed this \(RelativeAge.describe(from: lastUsed, to: now)) ago. It's your own file, so make sure you no longer need it."
    }
}

/// A total per kind of file, for the bar at the top of Large & Old Files.
public struct KindTotal: Sendable, Hashable, Identifiable {
    public var id: FileKind { kind }
    public let kind: FileKind
    public let bytes: Int64
    public let count: Int

    /// Totals for each kind that has files, biggest first.
    public static func totals(of items: [CleanableItem]) -> [KindTotal] {
        var bytes: [FileKind: Int64] = [:]
        var counts: [FileKind: Int] = [:]
        for item in items {
            let kind = item.kind ?? .other
            bytes[kind, default: 0] += item.sizeInBytes
            counts[kind, default: 0] += 1
        }
        return bytes.map { KindTotal(kind: $0.key, bytes: $0.value, count: counts[$0.key] ?? 0) }
            .sorted { $0.bytes > $1.bytes }
    }
}
