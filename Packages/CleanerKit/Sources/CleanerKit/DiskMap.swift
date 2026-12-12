import Foundation

/// One folder or file in the disk map, with the space it uses on disk.
public struct DiskNode: Identifiable, Sendable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let size: Int64
    public let isDirectory: Bool
    /// An app, library or other package, shown as one block.
    public let isPackage: Bool
    /// The biggest folders and files inside, biggest first. Smaller files are counted in `size` only.
    public let children: [DiskNode]

    /// Space used by files too small to get a block of their own.
    public var remainderSize: Int64 {
        max(0, size - children.reduce(0) { $0 + $1.size })
    }

    /// The node at a path below this one, if the map went that deep.
    public func node(at url: URL) -> DiskNode? {
        let target = url.standardizedFileURL.path
        if self.url.standardizedFileURL.path == target { return self }
        for child in children where target.hasPrefix(child.url.standardizedFileURL.path) {
            if let found = child.node(at: url) { return found }
        }
        return nil
    }
}

/// Measures a folder and the folders inside it, a few levels deep, in one pass.
public struct DiskMapScanner: Sendable {
    /// How many levels below the root get their own blocks.
    public var maxDepth: Int
    /// Files smaller than this are counted in their folder but get no block.
    public var minimumFileSize: Int64

    public init(maxDepth: Int = 3, minimumFileSize: Int64 = 50_000_000) {
        self.maxDepth = maxDepth
        self.minimumFileSize = minimumFileSize
    }

    /// The folder to map for "Whole disk": the data volume, which holds everything except macOS itself.
    public static var wholeDiskRoot: URL {
        let data = URL(fileURLWithPath: "/System/Volumes/Data")
        return FS.exists(data) ? data : URL(fileURLWithPath: "/")
    }

    private final class Box {
        let url: URL
        var size: Int64 = 0
        var isDirectory: Bool
        var isPackage: Bool
        var children: [String: Box] = [:]

        init(url: URL, isDirectory: Bool, isPackage: Bool) {
            self.url = url
            self.isDirectory = isDirectory
            self.isPackage = isPackage
        }

        func child(_ name: String, isDirectory: Bool) -> Box {
            if let existing = children[name] { return existing }
            let box = Box(url: url.appendingPathComponent(name, isDirectory: isDirectory), isDirectory: isDirectory, isPackage: false)
            children[name] = box
            return box
        }

        func freeze() -> DiskNode {
            DiskNode(
                url: url,
                name: url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent,
                size: size,
                isDirectory: isDirectory,
                isPackage: isPackage,
                children: children.values.filter { $0.size > 0 }.map { $0.freeze() }.sorted { $0.size > $1.size }
            )
        }
    }

    public func scan(_ root: URL, progress: (@Sendable (Int64) -> Void)? = nil) -> DiskNode {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isVolumeKey,
            .totalFileAllocatedSizeKey, .fileAllocatedSizeKey
        ]
        let keySet = Set(keys)
        let rootBox = Box(url: root, isDirectory: true, isPackage: false)
        let rootComponents = root.standardizedFileURL.pathComponents.count

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else { return rootBox.freeze() }

        var counted = 0
        while let url = enumerator.nextObject() as? URL {
            counted += 1
            if counted % 2_000 == 0 {
                if Task.isCancelled { break }
                progress?(rootBox.size)
            }
            guard let values = try? url.resourceValues(forKeys: keySet), values.isSymbolicLink != true else { continue }

            let components = Array(url.standardizedFileURL.pathComponents.dropFirst(rootComponents))
            guard !components.isEmpty else { continue }

            if values.isDirectory == true {
                // Don't wander onto other disks mounted inside this folder.
                if values.isVolume == true { enumerator.skipDescendants(); continue }
                if let box = descend(rootBox, components: components, isDirectory: true) {
                    box.isPackage = values.isPackage == true
                }
                continue
            }

            guard values.isRegularFile == true else { continue }
            let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            guard size > 0 else { continue }

            // Add the size to the root and every folder on the way down, stopping at the depth limit or a package.
            rootBox.size += size
            var box = rootBox
            var reachedParent = true
            for (index, name) in components.dropLast().enumerated() {
                if index >= maxDepth || box.isPackage {
                    reachedParent = false
                    break
                }
                box = box.child(name, isDirectory: true)
                box.size += size
            }
            // Big files close to the top get a block of their own.
            if reachedParent, !box.isPackage, components.count - 1 < maxDepth,
               size >= minimumFileSize, let name = components.last {
                box.child(name, isDirectory: false).size += size
            }
        }
        progress?(rootBox.size)
        return rootBox.freeze()
    }

    /// The box for a folder, created when it is within the depth limit and not inside a package.
    private func descend(_ root: Box, components: [String], isDirectory: Bool) -> Box? {
        guard components.count <= maxDepth else { return nil }
        var box = root
        for name in components {
            if box.isPackage { return nil }
            box = box.child(name, isDirectory: isDirectory)
        }
        return box
    }
}

/// Lays out blocks whose areas match their sizes, keeping them as square as possible.
/// This is the "squarified" treemap layout by Bruls, Huizing and van Wijk.
public enum Treemap {
    public struct Rect: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        public var area: Double { width * height }
    }

    /// One rectangle per value, in the same order as `values`. Zero or negative values get an empty rectangle.
    public static func layout(_ values: [Double], in bounds: Rect) -> [Rect] {
        var result = Array(repeating: Rect(x: bounds.x, y: bounds.y, width: 0, height: 0), count: values.count)
        let total = values.reduce(0) { $0 + max(0, $1) }
        guard total > 0, bounds.area > 0 else { return result }

        let scale = bounds.area / total
        var remaining = values.indices.filter { values[$0] > 0 }.sorted { values[$0] > values[$1] }
        var free = bounds

        while !remaining.isEmpty {
            let side = min(free.width, free.height)
            var row: [Int] = []
            var best = Double.infinity
            for index in remaining {
                let candidate = row + [index]
                let ratio = worstRatio(candidate.map { values[$0] * scale }, side: side)
                if row.isEmpty || ratio <= best {
                    row = candidate
                    best = ratio
                } else {
                    break
                }
            }
            remaining.removeFirst(row.count)
            if remaining.isEmpty {
                // The last row fills what is left, so rounding never leaves a gap.
                place(row, areas: row.map { values[$0] * scale }, in: &free, into: &result, fill: true)
            } else {
                place(row, areas: row.map { values[$0] * scale }, in: &free, into: &result, fill: false)
            }
        }
        return result
    }

    static func worstRatio(_ areas: [Double], side: Double) -> Double {
        let sum = areas.reduce(0, +)
        guard let largest = areas.max(), let smallest = areas.min(), sum > 0, side > 0, smallest > 0 else { return .infinity }
        let sideSquared = side * side
        let sumSquared = sum * sum
        return max(sideSquared * largest / sumSquared, sumSquared / (sideSquared * smallest))
    }

    private static func place(_ row: [Int], areas: [Double], in free: inout Rect, into result: inout [Rect], fill: Bool) {
        let sum = areas.reduce(0, +)
        guard sum > 0 else { return }
        if free.width >= free.height {
            // A column on the left.
            let width = fill ? free.width : min(free.width, sum / free.height)
            var y = free.y
            for (offset, index) in row.enumerated() {
                let height = offset == row.count - 1 ? free.y + free.height - y : areas[offset] / width
                result[index] = Rect(x: free.x, y: y, width: width, height: height)
                y += height
            }
            free.x += width
            free.width -= width
        } else {
            // A row along the top.
            let height = fill ? free.height : min(free.height, sum / free.width)
            var x = free.x
            for (offset, index) in row.enumerated() {
                let width = offset == row.count - 1 ? free.x + free.width - x : areas[offset] / height
                result[index] = Rect(x: x, y: free.y, width: width, height: height)
                x += width
            }
            free.y += height
            free.height -= height
        }
    }
}
