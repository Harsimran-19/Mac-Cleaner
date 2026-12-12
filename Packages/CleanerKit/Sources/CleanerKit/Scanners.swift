import Foundation

/// Finds data in ~/Library that belongs to apps that are no longer installed.
public struct LeftoverScanner: CleanupScanner {
    public let category = CleanupCategory.appLeftovers

    public init() {}

    public func scan(_ context: ScanContext) -> [CleanableItem] {
        var items: [CleanableItem] = []

        for location in LibraryLocation.all {
            for entry in FS.children(of: context.library(location.relativePath)) {
                if let item = evaluate(entry, in: location, context: context) {
                    items.append(item)
                }
            }
        }

        for entry in FS.children(of: context.library(LibraryLocation.launchAgents.relativePath)) {
            guard let agent = LaunchAgent(url: entry),
                  agent.isBroken,
                  !Identifier.isApple(agent.identifier),
                  context.policy.isAllowed(entry) else { continue }
            items.append(CleanableItem(
                url: entry,
                category: category,
                locationLabel: LibraryLocation.launchAgents.label,
                ownerName: Identifier.friendlyName(agent.identifier),
                ownerIdentifier: agent.identifier,
                sizeInBytes: DiskUsage.allocatedSize(of: entry),
                lastModified: FS.modificationDate(entry),
                confidence: .high,
                reason: "This login item tries to start \(agent.programPath ?? "a program"), which no longer exists."
            ))
        }
        return items
    }

    private func evaluate(_ entry: URL, in location: LibraryLocation, context: ScanContext) -> CleanableItem? {
        let ownerName: String
        let ownerIdentifier: String?
        var confidence: Confidence
        var reason: String

        switch location.candidate(for: entry.lastPathComponent) {
        case .ignore:
            return nil
        case .bundleID(let identifier):
            guard !Identifier.isApple(identifier), !context.isRunning(identifier) else { return nil }
            switch context.installedApps.ownership(ofIdentifier: identifier) {
            case .installed:
                return nil
            case .sameVendor(let vendor):
                confidence = .medium
                reason = "No installed app uses \(identifier), but other apps from the same developer (\(vendor)) are installed and might share it."
            case .none:
                confidence = .high
                reason = "No installed app has the identifier \(identifier). The app it belonged to was probably removed."
            }
            ownerName = Identifier.friendlyName(identifier)
            ownerIdentifier = identifier
        case .name(let name):
            guard !context.installedApps.isInstalled(named: name) else { return nil }
            confidence = .low
            reason = "No installed app named “\(name)” was found. This folder may belong to a command-line tool or a background service, so check it before removing."
            ownerName = name
            ownerIdentifier = nil
        }

        guard context.policy.isAllowed(entry) else { return nil }

        if context.isRecentlyActive(entry) {
            confidence = confidence.downgraded()
            reason += " It changed recently, so something may still be using it."
        }

        return CleanableItem(
            url: entry,
            category: category,
            locationLabel: location.label,
            ownerName: ownerName,
            ownerIdentifier: ownerIdentifier,
            sizeInBytes: DiskUsage.allocatedSize(of: entry),
            lastModified: FS.modificationDate(entry),
            confidence: confidence,
            reason: reason
        )
    }
}

/// Per-app caches in ~/Library/Caches and ~/.cache.
public struct CacheScanner: CleanupScanner {
    public let category = CleanupCategory.caches
    /// Smaller caches are not worth the user's attention.
    public var minimumSize: Int64 = 1_000_000

    public init() {}

    public func scan(_ context: ScanContext) -> [CleanableItem] {
        let folders: [(URL, String)] = [
            (context.library("Caches"), "Caches"),
            (context.home.appendingPathComponent(".cache"), "Command-line caches")
        ]
        var items: [CleanableItem] = []
        for (folder, label) in folders {
            for entry in FS.children(of: folder) {
                let name = entry.lastPathComponent
                guard !Identifier.isApple(name),
                      !Identifier.knownSystemNames.contains(Identifier.normalizedName(name)),
                      context.policy.isAllowed(entry) else { continue }

                let size = DiskUsage.allocatedSize(of: entry)
                guard size >= minimumSize else { continue }

                let isBundleID = Identifier.looksLikeBundleID(name)
                var confidence = Confidence.high
                var reason = "Cache files are rebuilt automatically when the app needs them."
                if isBundleID, context.isRunning(name) {
                    confidence = .medium
                    reason = "The app that owns this cache is running. Quit it before cleaning, so it doesn't lose work in progress."
                }
                items.append(CleanableItem(
                    url: entry,
                    category: category,
                    locationLabel: label,
                    ownerName: isBundleID ? Identifier.friendlyName(name) : name,
                    ownerIdentifier: isBundleID ? name : nil,
                    sizeInBytes: size,
                    lastModified: FS.modificationDate(entry),
                    confidence: confidence,
                    reason: reason
                ))
            }
        }
        return items
    }
}

/// App logs and crash reports in ~/Library/Logs.
public struct LogScanner: CleanupScanner {
    public let category = CleanupCategory.logs

    public init() {}

    public func scan(_ context: ScanContext) -> [CleanableItem] {
        FS.children(of: context.library("Logs")).compactMap { entry in
            let name = entry.lastPathComponent
            guard !Identifier.isApple(name), context.policy.isAllowed(entry) else { return nil }
            let size = DiskUsage.allocatedSize(of: entry)
            guard size > 0 else { return nil }
            let isCrashReports = name == "DiagnosticReports"
            return CleanableItem(
                url: entry,
                category: category,
                locationLabel: "Logs",
                ownerName: isCrashReports ? "Crash reports" : (Identifier.looksLikeBundleID(name) ? Identifier.friendlyName(name) : name),
                ownerIdentifier: Identifier.looksLikeBundleID(name) ? name : nil,
                sizeInBytes: size,
                lastModified: FS.modificationDate(entry),
                confidence: .high,
                reason: isCrashReports
                    ? "Reports from apps that crashed. Keep them only if you plan to send them to a developer."
                    : "Log files are only needed when troubleshooting a problem."
            )
        }
    }
}

/// Caches from Xcode and common package managers.
public struct DeveloperScanner: CleanupScanner {
    public let category = CleanupCategory.developer

    struct Target {
        let path: String
        let name: String
        let confidence: Confidence
        let reason: String
        /// List each child separately, such as one entry per iOS version.
        let perChild: Bool
    }

    static let targets: [Target] = [
        Target(path: "Library/Developer/Xcode/DerivedData", name: "Xcode build data", confidence: .high,
               reason: "Xcode recreates this automatically the next time you build. Your first build afterwards just takes a little longer.", perChild: false),
        Target(path: "Library/Developer/CoreSimulator/Caches", name: "Simulator caches", confidence: .high,
               reason: "The iOS Simulator recreates these caches when needed.", perChild: false),
        Target(path: "Library/Developer/Xcode/iOS DeviceSupport", name: "iOS device support", confidence: .medium,
               reason: "Debug symbols for devices you connected. Xcode copies them again the next time you connect that device.", perChild: true),
        Target(path: "Library/Developer/Xcode/watchOS DeviceSupport", name: "watchOS device support", confidence: .medium,
               reason: "Debug symbols for watches you connected. Xcode copies them again when needed.", perChild: true),
        Target(path: "Library/Developer/Xcode/Archives", name: "Xcode archive", confidence: .low,
               reason: "An app build you archived. Keep it if you need to read crash reports from that release.", perChild: true),
        Target(path: ".npm/_cacache", name: "npm cache", confidence: .high,
               reason: "Copies of packages npm already installed. Your projects keep their own node_modules.", perChild: false),
        Target(path: "Library/Caches/Homebrew", name: "Homebrew downloads", confidence: .high,
               reason: "Installers Homebrew already used. It downloads them again if you reinstall something.", perChild: false),
        Target(path: "Library/Caches/pip", name: "pip cache", confidence: .high,
               reason: "Downloaded Python packages. pip fetches them again when needed.", perChild: false),
        Target(path: "Library/Caches/Yarn", name: "Yarn cache", confidence: .high,
               reason: "Packages Yarn already installed. Your projects keep their own node_modules.", perChild: false),
        Target(path: ".gradle/caches", name: "Gradle cache", confidence: .high,
               reason: "Gradle downloads dependencies again on the next build.", perChild: false),
        Target(path: ".cargo/registry/cache", name: "Cargo cache", confidence: .high,
               reason: "Cargo downloads crates again when needed.", perChild: false),
        Target(path: "go/pkg/mod/cache", name: "Go module cache", confidence: .high,
               reason: "Go downloads modules again when needed.", perChild: false),
        Target(path: ".cocoapods/repos", name: "CocoaPods spec repos", confidence: .medium,
               reason: "CocoaPods downloads its spec repositories again on the next pod install.", perChild: false)
    ]

    public init() {}

    public func scan(_ context: ScanContext) -> [CleanableItem] {
        var items: [CleanableItem] = []
        for target in Self.targets {
            let root = context.home.appendingPathComponent(target.path)
            guard FS.exists(root) else { continue }
            let entries = target.perChild ? FS.children(of: root) : [root]
            for entry in entries {
                guard context.policy.isAllowed(entry) else { continue }
                let size = DiskUsage.allocatedSize(of: entry)
                guard size > 0 else { continue }
                items.append(CleanableItem(
                    url: entry,
                    category: category,
                    locationLabel: target.name,
                    ownerName: target.perChild ? "\(target.name): \(entry.lastPathComponent)" : target.name,
                    ownerIdentifier: nil,
                    sizeInBytes: size,
                    lastModified: FS.modificationDate(entry),
                    confidence: target.confidence,
                    reason: target.reason
                ))
            }
        }
        return items
    }
}

/// Disk images and installer packages in ~/Downloads.
public struct InstallerScanner: CleanupScanner {
    public let category = CleanupCategory.installers
    static let extensions: Set<String> = ["dmg", "pkg", "mpkg", "xip", "iso"]
    /// Installers older than this are pre-selected.
    public var ageForAutoSelect: TimeInterval = 14 * 24 * 60 * 60

    public init() {}

    public func scan(_ context: ScanContext) -> [CleanableItem] {
        FS.children(of: context.home.appendingPathComponent("Downloads")).compactMap { entry in
            guard Self.extensions.contains(entry.pathExtension.lowercased()),
                  context.policy.isAllowed(entry) else { return nil }
            let values = try? entry.resourceValues(forKeys: [.addedToDirectoryDateKey, .contentModificationDateKey])
            let date = values?.addedToDirectoryDate ?? values?.contentModificationDate
            let isOld = date.map { context.now.timeIntervalSince($0) > ageForAutoSelect } ?? false
            return CleanableItem(
                url: entry,
                category: category,
                locationLabel: "Downloads",
                ownerName: entry.deletingPathExtension().lastPathComponent,
                ownerIdentifier: nil,
                sizeInBytes: DiskUsage.allocatedSize(of: entry),
                lastModified: date,
                confidence: isOld ? .high : .medium,
                reason: isOld
                    ? "Installers are usually not needed once the app is installed."
                    : "You downloaded this recently. Make sure you've installed it before removing."
            )
        }
    }
}
