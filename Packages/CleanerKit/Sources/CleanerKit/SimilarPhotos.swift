import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// How alike photos must look to be grouped.
public enum PhotoSimilarity: Int, CaseIterable, Codable, Sendable, Identifiable {
    /// Bits that may differ between two 64-bit fingerprints.
    case nearlyIdentical = 4
    case verySimilar = 8
    case similar = 12

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .nearlyIdentical: return "Nearly identical"
        case .verySimilar: return "Very similar"
        case .similar: return "Similar"
        }
    }
}

/// What the finder learned about one photo.
public struct PhotoFingerprint: Sendable, Hashable {
    public let url: URL
    /// A difference hash: 64 bits that change little when a photo is resized or recompressed.
    public let hash: UInt64
    public let takenAt: Date
    /// Higher is sharper and better exposed.
    public let quality: Double
    public let pixelCount: Int
    public let bytes: Int64
}

/// Photos that look nearly the same. The first one is the best shot, which stays.
public struct SimilarPhotoGroup: Identifiable, Sendable, Hashable {
    public var id: String { photos[0].id }
    public let photos: [CleanableItem]
    /// The seconds between the first and last photo.
    public let timeSpan: TimeInterval

    public init(photos: [CleanableItem], timeSpan: TimeInterval) {
        self.photos = photos
        self.timeSpan = timeSpan
    }

    public var bestShot: CleanableItem { photos[0] }
    public var others: [CleanableItem] { Array(photos.dropFirst()) }
    public var reclaimableBytes: Int64 { others.reduce(0) { $0 + $1.sizeInBytes } }
}

/// Finds bursts and retakes: photos taken close together that look nearly the same.
/// Only image files in the user's folders are read. The Photos library is never opened.
public struct SimilarPhotoFinder: Sendable {
    public var similarity: PhotoSimilarity
    /// Photos further apart in time than this are never grouped.
    public var timeWindow: TimeInterval
    public var minimumSize: Int64

    public init(similarity: PhotoSimilarity = .verySimilar, timeWindow: TimeInterval = 10 * 60, minimumSize: Int64 = 30_000) {
        self.similarity = similarity
        self.timeWindow = timeWindow
        self.minimumSize = minimumSize
    }

    public func find(
        in roots: [URL],
        home: URL,
        policy: SafetyPolicy,
        progress: (@Sendable (Int) -> Void)? = nil
    ) -> [SimilarPhotoGroup] {
        let walker = PersonalFileWalker(
            roots: roots,
            policy: policy,
            category: .duplicates,
            keys: [.fileSizeKey, .totalFileAllocatedSizeKey, .creationDateKey, .contentModificationDateKey]
        )
        var candidates: [(URL, URLResourceValues)] = []
        walker.walk(progress: progress) { url, values, isPackage in
            if !isPackage, Int64(values.fileSize ?? 0) >= minimumSize, FileKind.of(url) == .image {
                candidates.append((url, values))
            }
            return true
        }

        let prints = Self.fingerprints(of: candidates)
        if Task.isCancelled { return [] }
        return Self.groups(prints, maxDistance: similarity.rawValue, timeWindow: timeWindow)
            .map { makeGroup($0, home: home) }
            .sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }

    func makeGroup(_ members: [PhotoFingerprint], home: URL) -> SimilarPhotoGroup {
        let ordered = members.sorted {
            if $0.quality != $1.quality { return $0.quality > $1.quality }
            if $0.pixelCount != $1.pixelCount { return $0.pixelCount > $1.pixelCount }
            return $0.takenAt < $1.takenAt
        }
        let times = members.map(\.takenAt)
        let span = (times.max() ?? .distantPast).timeIntervalSince(times.min() ?? .distantPast)
        let best = ordered[0].url.lastPathComponent
        let photos = ordered.enumerated().map { index, print in
            CleanableItem(
                url: print.url,
                category: .duplicates,
                locationLabel: print.url.folderLabel(home: home),
                ownerName: print.url.lastPathComponent,
                ownerIdentifier: nil,
                sizeInBytes: print.bytes,
                lastModified: print.takenAt,
                confidence: index == 0 ? .low : .medium,
                reason: index == 0
                    ? "The sharpest, best-lit shot in this group. It stays."
                    : "Looks nearly the same as \(best), which is sharper or better lit.",
                kind: .image
            )
        }
        return SimilarPhotoGroup(photos: photos, timeSpan: span)
    }

    /// Reads every photo in parallel.
    static func fingerprints(of candidates: [(URL, URLResourceValues)]) -> [PhotoFingerprint] {
        let lock = NSLock()
        var results: [PhotoFingerprint] = []
        DispatchQueue.concurrentPerform(iterations: candidates.count) { index in
            if Task.isCancelled { return }
            let (url, values) = candidates[index]
            guard let print = fingerprint(of: url, values: values) else { return }
            lock.lock()
            results.append(print)
            lock.unlock()
        }
        return results
    }

    static func fingerprint(of url: URL, values: URLResourceValues?) -> PhotoFingerprint? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let hash = differenceHash(thumbnail),
              let quality = quality(thumbnail) else { return nil }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? thumbnail.width
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? thumbnail.height
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let taken = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap(parseExifDate)
            ?? values?.creationDate ?? values?.contentModificationDate ?? .distantPast

        return PhotoFingerprint(
            url: url,
            hash: hash,
            takenAt: taken,
            quality: quality,
            pixelCount: width * height,
            bytes: Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        )
    }

    static func parseExifDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }

    /// Groups photos taken within `timeWindow` of each other whose hashes differ in at most `maxDistance` bits.
    static func groups(_ prints: [PhotoFingerprint], maxDistance: Int, timeWindow: TimeInterval) -> [[PhotoFingerprint]] {
        let sorted = prints.sorted { $0.takenAt < $1.takenAt }
        var parent = Array(sorted.indices)
        func root(_ index: Int) -> Int {
            var node = index
            while parent[node] != node {
                parent[node] = parent[parent[node]]
                node = parent[node]
            }
            return node
        }
        for i in sorted.indices {
            var j = i + 1
            while j < sorted.count, sorted[j].takenAt.timeIntervalSince(sorted[i].takenAt) <= timeWindow {
                if hammingDistance(sorted[i].hash, sorted[j].hash) <= maxDistance {
                    let left = root(i)
                    let right = root(j)
                    if left != right { parent[right] = left }
                }
                j += 1
            }
        }
        var clusters: [Int: [PhotoFingerprint]] = [:]
        for index in sorted.indices {
            clusters[root(index), default: []].append(sorted[index])
        }
        return clusters.values.filter { $0.count > 1 }.map { $0.sorted { $0.takenAt < $1.takenAt } }
    }

    public static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    /// Shrinks the image to 9 × 8 grey pixels and records whether each pixel is brighter than the next one.
    public static func differenceHash(_ image: CGImage) -> UInt64? {
        guard let pixels = grayscalePixels(image, width: 9, height: 8) else { return nil }
        var hash: UInt64 = 0
        for row in 0..<8 {
            for column in 0..<8 {
                hash <<= 1
                if pixels[row * 9 + column] > pixels[row * 9 + column + 1] { hash |= 1 }
            }
        }
        return hash
    }

    /// Sharpness (how much the edges vary), lowered for photos that are mostly black or mostly white.
    public static func quality(_ image: CGImage) -> Double? {
        let longest = max(image.width, image.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 128 / Double(longest))
        let width = max(3, Int(Double(image.width) * scale))
        let height = max(3, Int(Double(image.height) * scale))
        guard let pixels = grayscalePixels(image, width: width, height: height) else { return nil }

        var sum = 0.0
        var sumOfSquares = 0.0
        var count = 0.0
        var brightness = 0.0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let center = Double(pixels[y * width + x])
                let laplacian = 4 * center
                    - Double(pixels[(y - 1) * width + x]) - Double(pixels[(y + 1) * width + x])
                    - Double(pixels[y * width + x - 1]) - Double(pixels[y * width + x + 1])
                sum += laplacian
                sumOfSquares += laplacian * laplacian
                brightness += center
                count += 1
            }
        }
        guard count > 0 else { return nil }
        let mean = sum / count
        let variance = sumOfSquares / count - mean * mean
        let averageBrightness = brightness / count
        let exposure = (averageBrightness < 35 || averageBrightness > 225) ? 0.5 : 1.0
        return variance * exposure
    }

    static func grayscalePixels(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            // Transparent areas count as white, like they look in Finder.
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(rect)
            context.interpolationQuality = .medium
            context.draw(image, in: rect)
            return true
        }
        return drawn ? pixels : nil
    }
}
