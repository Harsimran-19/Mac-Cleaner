import Foundation
@testable import CleanerKit

/// A throwaway home folder with a fake ~/Library for tests.
final class TestHome {
    let url: URL
    let oldDate = Date().addingTimeInterval(-60 * 24 * 60 * 60)

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanerKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func makeFolder(_ relativePath: String, fileSize: Int = 4096, old: Bool = true) throws -> URL {
        let folder = url.appendingPathComponent(relativePath, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("data.bin")
        try Data(repeating: 7, count: fileSize).write(to: file)
        if old {
            try age(file)
            try age(folder)
        }
        return folder
    }

    @discardableResult
    func makeFile(_ relativePath: String, contents: Data = Data(repeating: 1, count: 2048), old: Bool = true) throws -> URL {
        let file = url.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file)
        if old { try age(file) }
        return file
    }

    func age(_ file: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: file.path)
    }

    func context(apps: [InstalledApp] = [], running: Set<String> = []) -> ScanContext {
        ScanContext(
            home: url,
            installedApps: InstalledAppIndex(apps: apps),
            runningBundleIDs: running
        )
    }

    static func app(_ name: String, _ bundleID: String) -> InstalledApp {
        InstalledApp(name: name, bundleIdentifier: bundleID, url: URL(fileURLWithPath: "/Applications/\(name).app"))
    }
}

/// Moves items into a folder instead of the real Trash.
struct FolderTrasher: Trasher {
    let folder: URL

    func trash(_ url: URL) async throws -> URL? {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}
