import XCTest
@testable import CleanerKit

final class SafetyPolicyTests: XCTestCase {
    func testAllowsItemsInsideLibraryFolders() throws {
        let home = try TestHome()
        let policy = SafetyPolicy(home: home.url)
        XCTAssertTrue(policy.isAllowed(home.url.appendingPathComponent("Library/Caches/org.example.tool")))
        XCTAssertTrue(policy.isAllowed(home.url.appendingPathComponent("Library/Preferences/org.videolan.vlc.plist")))
        XCTAssertTrue(policy.isAllowed(home.url.appendingPathComponent("Downloads/Installer.dmg")))
        XCTAssertTrue(policy.isAllowed(home.url.appendingPathComponent(".npm/_cacache")))
    }

    func testRefusesHomeAndTopLevelFolders() throws {
        let home = try TestHome()
        let policy = SafetyPolicy(home: home.url)
        XCTAssertFalse(policy.isAllowed(home.url))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Caches")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Application Support")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Downloads")))
    }

    func testRefusesPersonalFolders() throws {
        let home = try TestHome()
        let policy = SafetyPolicy(home: home.url)
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Documents/report.pdf")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Desktop/notes.txt")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Pictures/Photos Library.photoslibrary")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Mail/V10")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Keychains/login.keychain-db")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Group Containers/group.com.apple.notes")))
    }

    func testRefusesAppleItemsAndPathsOutsideHome() throws {
        let home = try TestHome()
        let policy = SafetyPolicy(home: home.url)
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Preferences/com.apple.finder.plist")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Containers/com.apple.Safari")))
        XCTAssertFalse(policy.isAllowed(URL(fileURLWithPath: "/System/Library/CoreServices")))
        XCTAssertFalse(policy.isAllowed(URL(fileURLWithPath: "/usr/local/bin/tool")))
        XCTAssertFalse(policy.isAllowed(home.url.appendingPathComponent("Library/Caches/../../Documents/x")))
    }

    func testDoesNotFollowSymlinkedParents() throws {
        let home = try TestHome()
        let outside = try TestHome()
        try outside.makeFolder("Secret")
        let link = home.url.appendingPathComponent("Library/Caches/escape")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside.url)
        let policy = SafetyPolicy(home: home.url)
        // The link itself may be removed, but nothing reached through it.
        XCTAssertTrue(policy.isAllowed(link))
        XCTAssertFalse(policy.isAllowed(link.appendingPathComponent("Secret")))
    }
}

final class InstalledAppIndexTests: XCTestCase {
    func testOwnership() {
        let index = InstalledAppIndex(apps: [
            TestHome.app("Chrome", "com.google.Chrome"),
            TestHome.app("Slack", "com.tinyspeck.slackmacgap")
        ])
        XCTAssertEqual(index.ownership(ofIdentifier: "com.google.Chrome"), .installed("com.google.chrome"))
        XCTAssertEqual(index.ownership(ofIdentifier: "com.google.Chrome.helper"), .installed("com.google.chrome"))
        XCTAssertEqual(index.ownership(ofIdentifier: "com.google.Keystone"), .sameVendor("com.google"))
        XCTAssertEqual(index.ownership(ofIdentifier: "org.videolan.vlc"), .none)
        XCTAssertTrue(index.isInstalled(named: "Slack"))
        XCTAssertTrue(index.isInstalled(named: "Google"))
        XCTAssertFalse(index.isInstalled(named: "Spotify"))
    }

    func testGenericVendorsDoNotCountAsSameDeveloper() {
        let index = InstalledAppIndex(apps: [TestHome.app("Tool", "com.github.someone.tool")])
        XCTAssertEqual(index.ownership(ofIdentifier: "com.github.other.thing"), .none)
    }
}

final class LeftoverScannerTests: XCTestCase {
    func testFindsDataOfRemovedAppsOnly() throws {
        let home = try TestHome()
        try home.makeFolder("Library/Application Support/org.videolan.vlc", fileSize: 10_000)
        try home.makeFile("Library/Preferences/org.videolan.vlc.plist")
        try home.makeFolder("Library/Containers/com.spotify.client")
        try home.makeFolder("Library/Saved Application State/org.videolan.vlc.savedState")
        try home.makeFile("Library/Preferences/com.google.Chrome.plist")
        try home.makeFolder("Library/Caches/com.google.Chrome.helper")
        try home.makeFile("Library/Preferences/com.apple.finder.plist")
        try home.makeFolder("Library/Application Support/CrashReporter")

        let items = LeftoverScanner().scan(home.context(apps: [TestHome.app("Google Chrome", "com.google.Chrome")]))
        let names = Set(items.map(\.name))

        XCTAssertEqual(names, [
            "org.videolan.vlc", "org.videolan.vlc.plist", "com.spotify.client", "org.videolan.vlc.savedState"
        ])
        XCTAssertTrue(items.allSatisfy { $0.confidence == .high })
        XCTAssertGreaterThan(items.first { $0.name == "org.videolan.vlc" }?.sizeInBytes ?? 0, 0)
    }

    func testRunningAppsAreNeverLeftovers() throws {
        let home = try TestHome()
        try home.makeFolder("Library/Application Support/com.example.agent")
        let items = LeftoverScanner().scan(home.context(running: ["com.example.agent"]))
        XCTAssertTrue(items.isEmpty)
    }

    func testRecentlyChangedItemsAreDowngraded() throws {
        let home = try TestHome()
        try home.makeFolder("Library/Application Support/org.videolan.vlc", old: false)
        let item = try XCTUnwrap(LeftoverScanner().scan(home.context()).first)
        XCTAssertEqual(item.confidence, .medium)
    }

    func testPlainNamesAreLowConfidence() throws {
        let home = try TestHome()
        try home.makeFolder("Library/Application Support/Spotify")
        try home.makeFolder("Library/Application Support/Slack")
        let items = LeftoverScanner().scan(home.context(apps: [TestHome.app("Slack", "com.tinyspeck.slackmacgap")]))
        XCTAssertEqual(items.map(\.name), ["Spotify"])
        XCTAssertEqual(items.first?.confidence, .low)
    }

    func testBrokenLaunchAgentsAreFound() throws {
        let home = try TestHome()
        let broken: [String: Any] = ["Label": "com.gone.updater", "ProgramArguments": ["/Applications/Gone.app/Contents/MacOS/updater"]]
        let working: [String: Any] = ["Label": "com.works.agent", "Program": "/bin/ls"]
        try home.makeFile("Library/LaunchAgents/com.gone.updater.plist",
                          contents: try PropertyListSerialization.data(fromPropertyList: broken, format: .xml, options: 0))
        try home.makeFile("Library/LaunchAgents/com.works.agent.plist",
                          contents: try PropertyListSerialization.data(fromPropertyList: working, format: .xml, options: 0))
        let items = LeftoverScanner().scan(home.context(apps: [TestHome.app("Works", "com.works.agent")]))
            .filter { $0.locationLabel == "Login Item" }
        XCTAssertEqual(items.map(\.name), ["com.gone.updater.plist"])
    }
}

final class OtherScannerTests: XCTestCase {
    func testCacheScannerSkipsAppleAndTinyCaches() throws {
        let home = try TestHome()
        try home.makeFolder("Library/Caches/com.spotify.client", fileSize: 2_000_000)
        try home.makeFolder("Library/Caches/com.apple.Safari", fileSize: 2_000_000)
        try home.makeFolder("Library/Caches/org.tiny.cache", fileSize: 10)
        let items = CacheScanner().scan(home.context())
        XCTAssertEqual(items.map(\.name), ["com.spotify.client"])
    }

    func testCacheOfRunningAppIsNotPreselected() throws {
        let home = try TestHome()
        try home.makeFolder("Library/Caches/com.spotify.client", fileSize: 2_000_000)
        let item = try XCTUnwrap(CacheScanner().scan(home.context(running: ["com.spotify.client"])).first)
        XCTAssertEqual(item.confidence, .medium)
    }

    func testInstallerScannerFindsDiskImages() throws {
        let home = try TestHome()
        try home.makeFile("Downloads/Thing.dmg")
        try home.makeFile("Downloads/Report.pdf")
        let items = InstallerScanner().scan(home.context())
        XCTAssertEqual(items.map(\.name), ["Thing.dmg"])
    }

    func testDeveloperScanner() throws {
        let home = try TestHome()
        try home.makeFolder("Library/Developer/Xcode/DerivedData/App-abc")
        try home.makeFolder("Library/Developer/Xcode/iOS DeviceSupport/17.0")
        let items = DeveloperScanner().scan(home.context())
        XCTAssertEqual(Set(items.map(\.name)), ["DerivedData", "17.0"])
    }

    func testEngineMergesDuplicatesAndKeepsMostConfident() async throws {
        let home = try TestHome()
        try home.makeFolder("Library/Caches/Homebrew", fileSize: 2_000_000)
        try home.makeFolder("Library/Caches/org.gone.app", fileSize: 2_000_000)
        let report = await ScanEngine().scan(context: home.context())
        let homebrew = try XCTUnwrap(report.items.first { $0.name == "Homebrew" })
        // Both the cache and developer scanners find it; the developer entry explains it better.
        XCTAssertEqual(homebrew.category, .developer)
        XCTAssertEqual(report.items.filter { $0.name == "Homebrew" }.count, 1)
        XCTAssertEqual(homebrew.confidence, .high)
        let gone = try XCTUnwrap(report.items.first { $0.name == "org.gone.app" })
        XCTAssertEqual(gone.category, .appLeftovers)
        XCTAssertEqual(report.items.filter { $0.name == "org.gone.app" }.count, 1)
    }
}

final class CleanerTests: XCTestCase {
    func testMovesToTrashAndRestores() async throws {
        let home = try TestHome()
        let folder = try home.makeFolder("Library/Application Support/org.videolan.vlc")
        let item = try XCTUnwrap(LeftoverScanner().scan(home.context()).first)
        let history = HistoryStore(fileURL: home.url.appendingPathComponent("history.json"))
        let cleaner = Cleaner(
            policy: SafetyPolicy(home: home.url),
            trasher: FolderTrasher(folder: home.url.appendingPathComponent("FakeTrash")),
            history: history
        )

        let outcome = await cleaner.moveToTrash([item])
        XCTAssertEqual(outcome.movedCount, 1)
        XCTAssertTrue(outcome.failures.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let saved = await history.all()
        XCTAssertEqual(saved.count, 1)

        let restored = await cleaner.restore(outcome.record)
        XCTAssertTrue(restored.failures.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("data.bin").path))
        let afterRestore = await history.all()
        XCTAssertEqual(afterRestore.first?.items.first?.restored, true)
    }

    func testRefusesUnsafeItemsEvenIfAsked() async throws {
        let home = try TestHome()
        let documents = try home.makeFolder("Documents/Taxes")
        let forged = CleanableItem(
            url: documents, category: .caches, locationLabel: "Caches", ownerName: "Taxes", ownerIdentifier: nil,
            sizeInBytes: 1, lastModified: nil, confidence: .high, reason: ""
        )
        let cleaner = Cleaner(
            policy: SafetyPolicy(home: home.url),
            trasher: FolderTrasher(folder: home.url.appendingPathComponent("FakeTrash")),
            history: HistoryStore(fileURL: home.url.appendingPathComponent("history.json"))
        )
        let outcome = await cleaner.moveToTrash([forged])
        XCTAssertEqual(outcome.movedCount, 0)
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: documents.path))
    }

    func testNestedSelectionsAreMovedOnce() {
        func item(_ path: String) -> CleanableItem {
            CleanableItem(url: URL(fileURLWithPath: path), category: .caches, locationLabel: "", ownerName: "",
                          ownerIdentifier: nil, sizeInBytes: 0, lastModified: nil, confidence: .high, reason: "")
        }
        let result = Cleaner.removingNested([item("/a/b"), item("/a/b/c"), item("/a/bc"), item("/a/b")])
        XCTAssertEqual(result.map(\.url.path), ["/a/b", "/a/bc"])
    }
}

final class UninstallerTests: XCTestCase {
    func testFindsFilesBelongingToApp() throws {
        let home = try TestHome()
        try home.makeFolder("Library/Application Support/com.example.Editor")
        try home.makeFolder("Library/Application Support/Editor")
        try home.makeFile("Library/Preferences/com.example.Editor.plist")
        try home.makeFolder("Library/Caches/com.example.Editor.ShipIt")
        try home.makeFile("Library/Preferences/ByHost/com.example.Editor.1234-ABCD.plist")
        try home.makeFile("Library/Preferences/com.other.App.plist")

        let appFolder = try home.makeFolder("Applications/Editor.app/Contents")
        let info: [String: Any] = ["CFBundleIdentifier": "com.example.Editor", "CFBundleName": "Editor"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: appFolder.appendingPathComponent("Info.plist"))
        let app = try XCTUnwrap(InstalledApp.load(from: home.url.appendingPathComponent("Applications/Editor.app")))

        let plan = try AppUninstaller().plan(for: app, context: home.context(apps: [app]))
        XCTAssertEqual(Set(plan.relatedItems.map(\.name)), [
            "com.example.Editor", "Editor", "com.example.Editor.plist", "com.example.Editor.ShipIt",
            "com.example.Editor.1234-ABCD.plist"
        ])
        XCTAssertEqual(plan.appItem.url.lastPathComponent, "Editor.app")
    }

    func testRefusesAppleApps() throws {
        let home = try TestHome()
        let safari = TestHome.app("Safari", "com.apple.Safari")
        XCTAssertThrowsError(try AppUninstaller().plan(for: safari, context: home.context()))
    }
}
