import Foundation
import CryptoKit

/// Which copy of a duplicate file to keep.
public enum KeeperRule: String, CaseIterable, Codable, Sendable, Identifiable {
    /// The copy in your main folders: not in Downloads or on the Desktop, and not named like a copy.
    case mainFolders
    case oldest
    case newest

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mainFolders: return "the copy in your main folders"
        case .oldest: return "the oldest copy"
        case .newest: return "the newest copy"
        }
    }
}

/// Files with exactly the same contents. The first file is the one to keep.
public struct DuplicateGroup: Identifiable, Sendable, Hashable {
    /// The SHA-256 of the contents.
    public let id: String
    public let files: [CleanableItem]
    /// Size of one copy.
    public let sizePerCopy: Int64
    /// Space freed by removing every copy but the first. Lower than the copies' size when some are APFS clones.
    public let reclaimableBytes: Int64

    public init(id: String, files: [CleanableItem], sizePerCopy: Int64, reclaimableBytes: Int64) {
        self.id = id
        self.files = files
        self.sizePerCopy = sizePerCopy
        self.reclaimableBytes = reclaimableBytes
    }

    public var keeper: CleanableItem { files[0] }
    public var extraCopies: [CleanableItem] { Array(files.dropFirst()) }
}

/// Finds files with identical contents in the user's folders.
///
/// Files are compared in three rounds so most are never read in full:
/// first by size, then by a hash of their first and last 64 KB, then by a hash of everything.
/// Hard links are counted once, because they are one file with two names.
public struct DuplicateFinder: Sendable {
    public var minimumSize: Int64
    public var keeperRule: KeeperRule

    static let sampleLength = 64 * 1024
    static let chunkLength = 1024 * 1024

    public init(minimumSize: Int64 = 1_000_000, keeperRule: KeeperRule = .mainFolders) {
        self.minimumSize = minimumSize
        self.keeperRule = keeperRule
    }

    struct Candidate {
        let url: URL
        let size: Int64
        let allocated: Int64
        let contentIdentifier: Int64?
        let created: Date?
        let modified: Date?
    }

    public func find(
        in roots: [URL],
        home: URL,
        policy: SafetyPolicy,
        progress: (@Sendable (Int) -> Void)? = nil
    ) -> [DuplicateGroup] {
        let walker = PersonalFileWalker(
            roots: roots,
            policy: policy,
            category: .duplicates,
            keys: [.fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
                   .fileContentIdentifierKey, .creationDateKey, .contentModificationDateKey]
        )

        var bySize: [Int64: [Candidate]] = [:]
        var seenInodes = Set<String>()
        walker.walk(progress: progress) { url, values, isPackage in
            guard !isPackage, let logical = values.fileSize, Int64(logical) >= minimumSize else { return true }
            if let inode = Self.inodeKey(url), !seenInodes.insert(inode).inserted { return true }
            bySize[Int64(logical), default: []].append(Candidate(
                url: url,
                size: Int64(logical),
                allocated: Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? logical),
                contentIdentifier: values.fileContentIdentifier,
                created: values.creationDate,
                modified: values.contentModificationDate
            ))
            return true
        }

        var groups: [DuplicateGroup] = []
        for (_, sameSize) in bySize where sameSize.count > 1 {
            if Task.isCancelled { return [] }
            for (sampleKey, sameSample) in Self.split(sameSize, by: { Self.sampleHash(of: $0.url, size: $0.size) }) {
                // Files no bigger than two samples were read in full already.
                let rounds = sameSample[0].size <= Int64(2 * Self.sampleLength)
                    ? [(sampleKey, sameSample)]
                    : Self.split(sameSample, by: { Self.fullHash(of: $0.url) })
                for (hash, identical) in rounds {
                    groups.append(makeGroup(identical, hash: hash, home: home))
                }
            }
        }
        return groups.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }

    /// Splits files into groups of two or more with the same key. Files whose key can't be read are dropped.
    static func split(_ files: [Candidate], by key: (Candidate) -> String?) -> [(String, [Candidate])] {
        var buckets: [String: [Candidate]] = [:]
        for file in files {
            guard let value = key(file) else { continue }
            buckets[value, default: []].append(file)
        }
        return buckets.filter { $0.value.count > 1 }.map { ($0.key, $0.value) }
    }

    func makeGroup(_ files: [Candidate], hash: String, home: URL) -> DuplicateGroup {
        let ordered = Self.orderForKeeping(files, rule: keeperRule, home: home)

        // Copies that are APFS clones of each other share their disk space. Removing a clone of a file
        // that stays frees almost nothing, so count each distinct piece of storage once.
        var storage = Set<Int64>()
        var reclaimable: Int64 = 0
        for (index, file) in ordered.enumerated() {
            let isNewStorage = file.contentIdentifier.map { storage.insert($0).inserted } ?? true
            if index > 0, isNewStorage { reclaimable += file.allocated }
        }

        let keeperPath = ordered[0].url.displayPath(home: home)
        let items = ordered.enumerated().map { index, file in
            CleanableItem(
                url: file.url,
                category: .duplicates,
                locationLabel: file.url.folderLabel(home: home),
                ownerName: file.url.lastPathComponent,
                ownerIdentifier: nil,
                sizeInBytes: file.allocated,
                lastModified: file.modified,
                confidence: index == 0 ? .low : .high,
                reason: index == 0
                    ? "This copy stays."
                    : "An exact copy of \(keeperPath), which stays.",
                kind: FileKind.of(file.url)
            )
        }
        return DuplicateGroup(id: hash, files: items, sizePerCopy: ordered[0].size, reclaimableBytes: reclaimable)
    }

    /// Puts the copy to keep first.
    static func orderForKeeping(_ files: [Candidate], rule: KeeperRule, home: URL) -> [Candidate] {
        switch rule {
        case .oldest:
            return files.sorted { ($0.created ?? .distantFuture, $0.url.path) < ($1.created ?? .distantFuture, $1.url.path) }
        case .newest:
            return files.sorted { ($0.modified ?? .distantPast, $1.url.path) > ($1.modified ?? .distantPast, $0.url.path) }
        case .mainFolders:
            return files.sorted {
                let left = placementPenalty($0.url, home: home)
                let right = placementPenalty($1.url, home: home)
                if left != right { return left < right }
                let leftDepth = $0.url.pathComponents.count
                let rightDepth = $1.url.pathComponents.count
                if leftDepth != rightDepth { return leftDepth < rightDepth }
                return ($0.created ?? .distantFuture, $0.url.path) < ($1.created ?? .distantFuture, $1.url.path)
            }
        }
    }

    /// Higher means a worse place to keep a file: Downloads, the Desktop, or a name like "Report copy.pdf".
    static func placementPenalty(_ url: URL, home: URL) -> Int {
        var penalty = 0
        let relative = url.path(relativeTo: home) ?? ""
        if relative.hasPrefix("Downloads/") { penalty += 4 }
        if relative.hasPrefix("Desktop/") { penalty += 2 }
        if looksLikeCopy(url.deletingPathExtension().lastPathComponent) { penalty += 3 }
        return penalty
    }

    private static let copyNamePattern = try! NSRegularExpression(
        pattern: #"( copy( \d+)?| \(\d+\)|[ _-]\d{1,2})$"#,
        options: [.caseInsensitive]
    )

    static func looksLikeCopy(_ name: String) -> Bool {
        copyNamePattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    static func inodeKey(_ url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return "\(info.st_dev):\(info.st_ino)"
    }

    /// A hash of the first and last 64 KB.
    static func sampleHash(of url: URL, size: Int64) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            guard let head = try handle.read(upToCount: sampleLength) else { return nil }
            hasher.update(data: head)
            if size > Int64(2 * sampleLength) {
                try handle.seek(toOffset: UInt64(size) - UInt64(sampleLength))
                guard let tail = try handle.read(upToCount: sampleLength) else { return nil }
                hasher.update(data: tail)
            } else if let rest = try handle.readToEnd() {
                hasher.update(data: rest)
            }
        } catch {
            return nil
        }
        return hex(hasher.finalize())
    }

    /// A hash of the whole file, read 1 MB at a time.
    static func fullHash(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while true {
                if Task.isCancelled { return nil }
                guard let chunk = try handle.read(upToCount: chunkLength), !chunk.isEmpty else { break }
                hasher.update(data: chunk)
            }
        } catch {
            return nil
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

extension URL {
    /// The path with the home folder shown as `~`.
    func displayPath(home: URL) -> String {
        path(relativeTo: home).map { "~/" + $0 } ?? path
    }
}
