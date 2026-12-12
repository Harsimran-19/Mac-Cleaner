import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import CleanerKit

final class PersonalFilePolicyTests: XCTestCase {
    func testPersonalFilesAreAllowedOnlyForPersonalCategories() throws {
        let home = try TestHome()
        let policy = SafetyPolicy(home: home.url)
        let report = home.url.appendingPathComponent("Documents/report.pdf")
        XCTAssertTrue(policy.isAllowed(report, category: .largeFiles))
        XCTAssertTrue(policy.isAllowed(report, category: .duplicates))
        XCTAssertTrue(policy.isAllowed(home.url.appendingPathComponent("Projects/old/build.zip"), category: .largeFiles))
        XCTAssertFalse(policy.isAllowed(report))
        XCTAssertFalse(policy.isAllowed(report, category: .caches))
    }

    func testPersonalFilesStayOutOfProtectedPlaces() throws {
        let home = try TestHome()
        let policy = SafetyPolicy(home: home.url)
        let refused = [
            "Documents",
            "Library/Caches/thing.bin",
            ".ssh/id_rsa",
            "Pictures/Photos Library.photoslibrary",
            "Pictures/Photos Library.photoslibrary/originals/IMG_1.heic",
            "Music/Music/Music Library.musiclibrary",
            "Downloads/Tool.app/Contents/MacOS/Tool",
            "Documents/com.apple.notes/data.bin"
        ]
        for path in refused {
            XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent(path), category: .largeFiles), path)
        }
        XCTAssertFalse(policy.isAllowed(URL(fileURLWithPath: "/Users/Shared/movie.mov"), category: .largeFiles))
        XCTAssertTrue(policy.isAllowed(home.url.appendingPathComponent("Downloads/Tool.app"), category: .largeFiles))
    }

    func testCategoryExceptionsOpenOnlyTheirOwnFolder() throws {
        let home = try TestHome()
        let policy = SafetyPolicy(home: home.url)
        let attachment = home.url.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/1234/invoice.pdf")
        XCTAssertTrue(policy.isAllowed(attachment, category: .mailAttachments))
        XCTAssertFalse(policy.isAllowed(attachment))
        XCTAssertFalse(policy.isAllowed(attachment, category: .caches))
        XCTAssertFalse(policy.isAllowed(attachment.deletingLastPathComponent().deletingLastPathComponent(), category: .mailAttachments))

        let backup = home.url.appendingPathComponent("Library/Application Support/MobileSync/Backup/00008030-ABC")
        XCTAssertTrue(policy.isAllowed(backup, category: .backups))
        XCTAssertFalse(policy.isAllowed(backup))
        XCTAssertFalse(policy.isAllowed(backup.deletingLastPathComponent(), category: .backups))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Mail/V10/x"), category: .mailAttachments))
    }

    func testCleanerMovesPersonalFilesOnlyForTheirCategory() async throws {
        let home = try TestHome()
        let movie = try home.makeFile("Movies/old.mov", contents: Data(repeating: 3, count: 50_000))
        let cleaner = Cleaner(
            policy: SafetyPolicy(home: home.url),
            trasher: FolderTrasher(folder: home.url.appendingPathComponent("FakeTrash")),
            history: HistoryStore(fileURL: home.url.appendingPathComponent("history.json"))
        )
        let wrongCategory = CleanableItem(
            url: movie, category: .caches, locationLabel: "Movies", ownerName: "old.mov", ownerIdentifier: nil,
            sizeInBytes: 50_000, lastModified: nil, confidence: .high, reason: ""
        )
        let refused = await cleaner.moveToTrash([wrongCategory])
        XCTAssertEqual(refused.movedCount, 0)
        XCTAssertTrue(FS.exists(movie))

        let largeFile = CleanableItem(
            url: movie, category: .largeFiles, locationLabel: "Movies", ownerName: "old.mov", ownerIdentifier: nil,
            sizeInBytes: 50_000, lastModified: nil, confidence: .low, reason: ""
        )
        let moved = await cleaner.moveToTrash([largeFile])
        XCTAssertEqual(moved.movedCount, 1)
        XCTAssertFalse(FS.exists(movie))
    }
}

final class LargeFileFinderTests: XCTestCase {
    func testFindsBigFilesNotUsedRecently() throws {
        let home = try TestHome()
        let megabyte = 1_048_576
        let old = try home.makeFile("Movies/Trip.mov", contents: Data(repeating: 1, count: 3 * megabyte))
        let recent = try home.makeFile("Downloads/new.zip", contents: Data(repeating: 2, count: 2 * megabyte))
        try home.makeFile("Documents/small.txt", contents: Data(repeating: 3, count: 10_000))
        try home.makeFile(".hidden/secret.bin", contents: Data(repeating: 4, count: 3 * megabyte))
        try home.makeFile("Library/Caches/big.bin", contents: Data(repeating: 5, count: 3 * megabyte))

        // Pretend it is 90 days from now, and the zip was changed yesterday.
        let now = Date().addingTimeInterval(90 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-86_400)], ofItemAtPath: recent.path)

        let roots = PersonalFolders.defaultRoots(home: home.url)
        XCTAssertEqual(Set(roots.map(\.lastPathComponent)), ["Movies", "Downloads", "Documents"])

        let finder = LargeFileFinder(minimumSize: Int64(megabyte), unusedFor: 30 * 86_400, useSpotlight: false)
        let found = finder.find(in: roots, home: home.url, policy: SafetyPolicy(home: home.url), now: now)
        XCTAssertEqual(found.map(\.url.lastPathComponent), [old.lastPathComponent])
        XCTAssertEqual(found.first?.kind, .video)
        XCTAssertEqual(found.first?.category, .largeFiles)
        XCTAssertEqual(found.first?.confidence, .low)
        XCTAssertEqual(found.first?.locationLabel, "Movies")

        let everything = LargeFileFinder(minimumSize: Int64(megabyte), unusedFor: nil, useSpotlight: false)
            .find(in: roots, home: home.url, policy: SafetyPolicy(home: home.url), now: now)
        XCTAssertEqual(everything.map(\.url.lastPathComponent), ["Trip.mov", "new.zip"])
        XCTAssertEqual(KindTotal.totals(of: everything).map(\.kind), [.video, .archive])
    }

    func testFileKinds() {
        XCTAssertEqual(FileKind.of(URL(fileURLWithPath: "/a/b.mp4")), .video)
        XCTAssertEqual(FileKind.of(URL(fileURLWithPath: "/a/b.dmg")), .diskImage)
        XCTAssertEqual(FileKind.of(URL(fileURLWithPath: "/a/b.xip")), .archive)
        XCTAssertEqual(FileKind.of(URL(fileURLWithPath: "/a/b.wav")), .audio)
        XCTAssertEqual(FileKind.of(URL(fileURLWithPath: "/a/b.heic")), .image)
        XCTAssertEqual(FileKind.of(URL(fileURLWithPath: "/a/b.pdf")), .document)
        XCTAssertEqual(FileKind.of(URL(fileURLWithPath: "/a/b")), .other)
    }

    func testRelativeAge() {
        let now = Date()
        XCTAssertEqual(RelativeAge.describe(from: now.addingTimeInterval(-3 * 86_400), to: now), "3 days")
        XCTAssertEqual(RelativeAge.describe(from: now.addingTimeInterval(-240 * 86_400), to: now), "8 months")
        XCTAssertEqual(RelativeAge.describe(from: now.addingTimeInterval(-800 * 86_400), to: now), "2 years")
    }
}

final class DuplicateFinderTests: XCTestCase {
    func testFindsExactCopiesAndKeepsTheOneInMainFolders() throws {
        let home = try TestHome()
        let contents = Data((0..<1_500_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let original = try home.makeFile("Documents/Work/report.pdf", contents: contents)
        try home.makeFile("Downloads/report.pdf", contents: contents)
        try home.makeFile("Desktop/report copy.pdf", contents: contents)
        // A hard link is the same file under another name, so it is not a copy.
        try FileManager.default.linkItem(at: original, to: home.url.appendingPathComponent("Documents/link.pdf"))

        // Same size, different last byte.
        var lastByte = contents
        lastByte[lastByte.count - 1] ^= 0xFF
        try home.makeFile("Documents/almost.pdf", contents: lastByte)

        // Same size, same start and end, different middle: only the full hash tells them apart.
        var middle = Data(repeating: 9, count: 400_000)
        try home.makeFile("Documents/middle-a.bin", contents: middle)
        middle[200_000] = 1
        try home.makeFile("Documents/middle-b.bin", contents: middle)

        let finder = DuplicateFinder(minimumSize: 100_000)
        let groups = finder.find(in: PersonalFolders.defaultRoots(home: home.url), home: home.url, policy: SafetyPolicy(home: home.url))
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.files.count, 3)
        // Either name of the hard-linked original may be kept, but never the one in Downloads or on the Desktop.
        XCTAssertEqual(group.keeper.url.deletingLastPathComponent().path(relativeTo: home.url).map { $0.hasPrefix("Documents") }, true)
        XCTAssertEqual(Set(group.extraCopies.map(\.url.lastPathComponent)), ["report.pdf", "report copy.pdf"])
        XCTAssertTrue(group.extraCopies.allSatisfy { $0.category == .duplicates && $0.confidence == .high })
        XCTAssertEqual(group.sizePerCopy, Int64(contents.count))
        XCTAssertGreaterThanOrEqual(group.reclaimableBytes, 2 * Int64(contents.count))
    }

    func testClonesFreeNoSpace() throws {
        let home = try TestHome()
        let original = try home.makeFile("Documents/video.mov", contents: Data((0..<600_000).map { UInt8(truncatingIfNeeded: $0) }))
        let clone = home.url.appendingPathComponent("Documents/video copy.mov")
        try FileManager.default.copyItem(at: original, to: clone)
        let keys: Set<URLResourceKey> = [.fileContentIdentifierKey]
        let originalID = try original.resourceValues(forKeys: keys).fileContentIdentifier
        let cloneID = try clone.resourceValues(forKeys: keys).fileContentIdentifier
        guard let originalID, originalID == cloneID else {
            throw XCTSkip("This volume did not make an APFS clone.")
        }
        let groups = DuplicateFinder(minimumSize: 100_000)
            .find(in: [home.url.appendingPathComponent("Documents")], home: home.url, policy: SafetyPolicy(home: home.url))
        XCTAssertEqual(groups.first?.files.count, 2)
        XCTAssertEqual(groups.first?.reclaimableBytes, 0)
    }

    func testCopyNames() {
        XCTAssertTrue(DuplicateFinder.looksLikeCopy("Report copy"))
        XCTAssertTrue(DuplicateFinder.looksLikeCopy("Report copy 2"))
        XCTAssertTrue(DuplicateFinder.looksLikeCopy("Report (1)"))
        XCTAssertFalse(DuplicateFinder.looksLikeCopy("Report"))
        XCTAssertFalse(DuplicateFinder.looksLikeCopy("IMG_0042"))
    }
}

final class SimilarPhotoTests: XCTestCase {
    /// Bright on the left, dark on the right, with a dark block near the top left.
    func patternA(brightness: CGFloat = 0) -> CGImage {
        makeImage { context, size in
            for x in 0..<size {
                let gray = 0.85 - 0.6 * CGFloat(x) / CGFloat(size) + brightness
                context.setFillColor(gray: gray, alpha: 1)
                context.fill(CGRect(x: x, y: 0, width: 1, height: size))
            }
            context.setFillColor(gray: 0.1, alpha: 1)
            context.fill(CGRect(x: 30, y: 150, width: 70, height: 60))
        }
    }

    /// Dark on the left, bright on the right, with a light circle.
    func patternB() -> CGImage {
        makeImage { context, size in
            for x in 0..<size {
                let gray = 0.15 + 0.7 * CGFloat(x) / CGFloat(size)
                context.setFillColor(gray: gray, alpha: 1)
                context.fill(CGRect(x: x, y: 0, width: 1, height: size))
            }
            context.setFillColor(gray: 0.95, alpha: 1)
            context.fillEllipse(in: CGRect(x: 60, y: 40, width: 120, height: 120))
        }
    }

    /// Pattern A shrunk to 16 × 16 and blown up again, so its edges are soft.
    func blurredA() -> CGImage {
        let small = makeImage(size: 16) { context, size in
            context.interpolationQuality = .high
            context.draw(self.patternA(), in: CGRect(x: 0, y: 0, width: size, height: size))
        }
        return makeImage { context, size in
            context.interpolationQuality = .high
            context.draw(small, in: CGRect(x: 0, y: 0, width: size, height: size))
        }
    }

    func makeImage(size: Int = 256, draw: (CGContext, Int) -> Void) -> CGImage {
        let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        draw(context, size)
        return context.makeImage()!
    }

    func writePNG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    func testHashesMatchSimilarPhotosAndSeparateDifferentOnes() throws {
        let a = try XCTUnwrap(SimilarPhotoFinder.differenceHash(patternA()))
        let brighter = try XCTUnwrap(SimilarPhotoFinder.differenceHash(patternA(brightness: 0.05)))
        let blurred = try XCTUnwrap(SimilarPhotoFinder.differenceHash(blurredA()))
        let b = try XCTUnwrap(SimilarPhotoFinder.differenceHash(patternB()))
        XCTAssertLessThanOrEqual(SimilarPhotoFinder.hammingDistance(a, brighter), 4)
        XCTAssertLessThanOrEqual(SimilarPhotoFinder.hammingDistance(a, blurred), PhotoSimilarity.similar.rawValue)
        XCTAssertGreaterThan(SimilarPhotoFinder.hammingDistance(a, b), 24)
    }

    func testSharpPhotosScoreHigherThanBlurryOnes() throws {
        let sharp = try XCTUnwrap(SimilarPhotoFinder.quality(patternA()))
        let blurry = try XCTUnwrap(SimilarPhotoFinder.quality(blurredA()))
        XCTAssertGreaterThan(sharp, blurry)
    }

    func testGroupsABurstAndKeepsTheSharpestShot() throws {
        let home = try TestHome()
        try writePNG(blurredA(), to: home.url.appendingPathComponent("Pictures/Beach/IMG_1.png"))
        try writePNG(patternA(), to: home.url.appendingPathComponent("Pictures/Beach/IMG_2.png"))
        try writePNG(patternA(brightness: 0.05), to: home.url.appendingPathComponent("Pictures/Beach/IMG_3.png"))
        try writePNG(patternB(), to: home.url.appendingPathComponent("Pictures/Other/IMG_4.png"))

        let finder = SimilarPhotoFinder(similarity: .similar, minimumSize: 0)
        let groups = finder.find(in: [home.url.appendingPathComponent("Pictures")], home: home.url, policy: SafetyPolicy(home: home.url))
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(Set(group.photos.map(\.name)), ["IMG_1.png", "IMG_2.png", "IMG_3.png"])
        XCTAssertNotEqual(group.bestShot.name, "IMG_1.png")
        XCTAssertTrue(group.others.allSatisfy { $0.category == .duplicates })
    }

    func testPhotosFarApartInTimeAreNotGrouped() {
        let start = Date()
        let prints = [
            PhotoFingerprint(url: URL(fileURLWithPath: "/a.jpg"), hash: 0b1010, takenAt: start, quality: 1, pixelCount: 1, bytes: 1),
            PhotoFingerprint(url: URL(fileURLWithPath: "/b.jpg"), hash: 0b1011, takenAt: start.addingTimeInterval(30), quality: 1, pixelCount: 1, bytes: 1),
            PhotoFingerprint(url: URL(fileURLWithPath: "/c.jpg"), hash: 0b1010, takenAt: start.addingTimeInterval(86_400), quality: 1, pixelCount: 1, bytes: 1)
        ]
        let groups = SimilarPhotoFinder.groups(prints, maxDistance: 4, timeWindow: 600)
        XCTAssertEqual(groups.map { $0.map(\.url.lastPathComponent) }, [["a.jpg", "b.jpg"]])
    }
}

final class DiskMapTests: XCTestCase {
    func testMeasuresFoldersAndStopsAtPackages() throws {
        let home = try TestHome()
        let megabyte = 1_048_576
        try home.makeFile("Documents/a.bin", contents: Data(repeating: 1, count: 2 * megabyte))
        try home.makeFile("Documents/Deep/x/y/z.bin", contents: Data(repeating: 2, count: megabyte))
        try home.makeFile("Movies/m.mov", contents: Data(repeating: 3, count: 4 * megabyte))
        try home.makeFile("Apps/Foo.app/Contents/MacOS/Foo", contents: Data(repeating: 4, count: megabyte))

        let map = DiskMapScanner(maxDepth: 2, minimumFileSize: Int64(megabyte + megabyte / 2)).scan(home.url)
        XCTAssertEqual(map.size, DiskUsage.allocatedSize(of: home.url))
        XCTAssertEqual(map.children.first?.name, "Movies")

        let documents = try XCTUnwrap(map.children.first { $0.name == "Documents" })
        XCTAssertEqual(Set(documents.children.map(\.name)), ["a.bin", "Deep"])
        let deep = try XCTUnwrap(map.node(at: home.url.appendingPathComponent("Documents/Deep")))
        XCTAssertTrue(deep.children.isEmpty)
        XCTAssertGreaterThanOrEqual(deep.size, Int64(megabyte))

        XCTAssertEqual(documents.remainderSize, 0)

        // With more levels, the app still shows as one block.
        let deeper = DiskMapScanner(maxDepth: 4, minimumFileSize: 1).scan(home.url)
        let app = try XCTUnwrap(deeper.node(at: home.url.appendingPathComponent("Apps/Foo.app")))
        XCTAssertTrue(app.isPackage)
        XCTAssertTrue(app.children.isEmpty)
        XCTAssertGreaterThanOrEqual(app.size, Int64(megabyte))
        XCTAssertEqual(deeper.size, map.size)
    }

    func testTreemapFillsTheBoundsWithoutOverlaps() {
        let values: [Double] = [6, 6, 4, 3, 2, 2, 1, 0]
        let bounds = Treemap.Rect(x: 0, y: 0, width: 6, height: 4)
        let rects = Treemap.layout(values, in: bounds)
        XCTAssertEqual(rects.count, values.count)
        XCTAssertEqual(rects[7].area, 0)
        for (rect, value) in zip(rects, values) where value > 0 {
            XCTAssertEqual(rect.area, value, accuracy: 0.0001)
            XCTAssertGreaterThanOrEqual(rect.x, -0.0001)
            XCTAssertGreaterThanOrEqual(rect.y, -0.0001)
            XCTAssertLessThanOrEqual(rect.x + rect.width, 6.0001)
            XCTAssertLessThanOrEqual(rect.y + rect.height, 4.0001)
        }
        for i in rects.indices {
            for j in rects.indices where j > i {
                let a = rects[i], b = rects[j]
                let overlapWidth = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
                let overlapHeight = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
                XCTAssertFalse(overlapWidth > 0.0001 && overlapHeight > 0.0001, "\(i) overlaps \(j)")
            }
        }
        // The squarified layout keeps blocks close to square.
        let worst = rects.prefix(7).map { max($0.width / $0.height, $0.height / $0.width) }.max() ?? 0
        XCTAssertLessThan(worst, 3)
    }
}

final class MoreScannerTests: XCTestCase {
    func testMailAttachments() throws {
        let home = try TestHome()
        let downloads = "Library/Containers/com.apple.mail/Data/Library/Mail Downloads"
        try home.makeFile("\(downloads)/A1/invoice.pdf", contents: Data(repeating: 1, count: 20_000))
        let edited = try home.makeFile("\(downloads)/B2/contract.docx", contents: Data(repeating: 2, count: 20_000), old: false)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(3600)], ofItemAtPath: edited.path)
        try home.age(home.url.appendingPathComponent("\(downloads)/A1"))

        let items = MailAttachmentScanner().scan(home.context())
        let invoice = try XCTUnwrap(items.first { $0.ownerName == "invoice.pdf" })
        XCTAssertEqual(invoice.confidence, .high)
        XCTAssertEqual(invoice.category, .mailAttachments)
        let contract = try XCTUnwrap(items.first { $0.ownerName == "contract.docx" })
        XCTAssertEqual(contract.confidence, .low)
    }

    func testDeviceBackups() throws {
        let home = try TestHome()
        let root = "Library/Application Support/MobileSync/Backup"
        let now = Date()
        try writeBackup(home, "\(root)/AAA", id: "AAA", name: "Sam's iPhone", date: now.addingTimeInterval(-10 * 86_400))
        try writeBackup(home, "\(root)/AAA-20240101-101010", id: "AAA", name: "Sam's iPhone", date: now.addingTimeInterval(-300 * 86_400))
        try writeBackup(home, "\(root)/BBB", id: "BBB", name: "iPad Air", date: now.addingTimeInterval(-700 * 86_400))

        let items = DeviceBackupScanner().scan(home.context())
        XCTAssertEqual(items.count, 3)
        let byFolder = Dictionary(uniqueKeysWithValues: items.map { ($0.url.lastPathComponent, $0) })
        XCTAssertEqual(byFolder["AAA"]?.confidence, .low)
        XCTAssertEqual(byFolder["AAA-20240101-101010"]?.confidence, .medium)
        XCTAssertEqual(byFolder["BBB"]?.confidence, .medium)
        XCTAssertEqual(byFolder["BBB"]?.ownerName, "iPad Air")
        XCTAssertTrue(items.allSatisfy { $0.confidence < .high })
    }

    private func writeBackup(_ home: TestHome, _ path: String, id: String, name: String, date: Date) throws {
        let folder = try home.makeFolder(path, fileSize: 30_000)
        let info: [String: Any] = ["Unique Identifier": id, "Device Name": name, "Last Backup Date": date]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: folder.appendingPathComponent("Info.plist"))
    }

    func testSimulators() throws {
        let home = try TestHome()
        let devices = "Library/Developer/CoreSimulator/Devices"
        for udid in ["AAAA-1", "BBBB-2", "CCCC-3", "DDDD-4"] {
            try home.makeFolder("\(devices)/\(udid)", fileSize: 10_000)
        }
        let now = Date()
        let known = [
            SimulatorDevice(udid: "AAAA-1", name: "iPhone 12", runtime: "iOS 15.0", isAvailable: false, lastBootedAt: nil),
            SimulatorDevice(udid: "bbbb-2", name: "iPhone 15 Pro", runtime: "iOS 17.2", isAvailable: true,
                            lastBootedAt: now.addingTimeInterval(-300 * 86_400)),
            SimulatorDevice(udid: "CCCC-3", name: "iPhone 16", runtime: "iOS 18.0", isAvailable: true,
                            lastBootedAt: now.addingTimeInterval(-86_400))
        ]
        let items = SimulatorScanner(listDevices: { known }).scan(home.context())
        let byFolder = Dictionary(uniqueKeysWithValues: items.map { ($0.url.lastPathComponent, $0) })
        XCTAssertEqual(byFolder["AAAA-1"]?.confidence, .high)
        XCTAssertEqual(byFolder["AAAA-1"]?.ownerName, "iPhone 12, iOS 15.0")
        XCTAssertEqual(byFolder["BBBB-2"]?.confidence, .medium)
        XCTAssertNil(byFolder["CCCC-3"])
        XCTAssertEqual(byFolder["DDDD-4"]?.confidence, .medium)

        let withoutXcode = SimulatorScanner(listDevices: { nil }).scan(home.context())
        XCTAssertEqual(withoutXcode.count, 4)
        XCTAssertTrue(withoutXcode.allSatisfy { $0.confidence == .medium })
    }

    func testParsesSimctlOutput() throws {
        let json = """
        {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-17-2": [
          {"udid": "U1", "name": "iPhone 15", "isAvailable": true, "lastBootedAt": "2024-05-01T10:00:00Z"},
          {"udid": "U2", "name": "iPad", "isAvailable": false}
        ]}}
        """
        let devices = try XCTUnwrap(SimulatorScanner.parseDeviceList(Data(json.utf8)))
        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(devices.first { $0.udid == "U1" }?.runtime, "iOS 17.2")
        XCTAssertNotNil(devices.first { $0.udid == "U1" }?.lastBootedAt)
        XCTAssertEqual(devices.first { $0.udid == "U2" }?.isAvailable, false)
        XCTAssertEqual(SimulatorScanner.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-10-0"), "watchOS 10.0")
    }
}
