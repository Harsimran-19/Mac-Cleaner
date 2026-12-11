import Foundation
import Security

/// An app and everything it left in ~/Library.
public struct UninstallPlan: Sendable {
    public let app: InstalledApp
    public let appItem: CleanableItem
    public let relatedItems: [CleanableItem]

    public var allItems: [CleanableItem] { [appItem] + relatedItems }
    public var totalSize: Int64 { allItems.reduce(0) { $0 + $1.sizeInBytes } }
}

/// Finds the files that belong to one app, so it can be removed completely.
public struct AppUninstaller: Sendable {
    public enum PlanError: Error, LocalizedError {
        case appleApp(String)

        public var errorDescription: String? {
            switch self {
            case .appleApp(let name): return "\(name) is part of macOS and can't be removed."
            }
        }
    }

    public init() {}

    public func plan(for app: InstalledApp, context: ScanContext) throws -> UninstallPlan {
        guard !app.isApple else { throw PlanError.appleApp(app.name) }

        let bundleID = app.bundleIdentifier.lowercased()
        let names = Set([app.name, app.url.deletingPathExtension().lastPathComponent, app.executableName ?? ""]
            .map(Identifier.normalizedName)
            .filter { $0.count >= 3 })
        let teamID = Self.teamIdentifier(ofAppAt: app.url)
        let otherApps = context.installedApps.apps.filter { $0.bundleIdentifier.lowercased() != bundleID }
        let vendor = Identifier.vendorPrefix(bundleID)
        let vendorHasOtherApps = vendor.map { vendor in
            otherApps.contains { Identifier.vendorPrefix($0.bundleIdentifier) == vendor }
        } ?? false

        var related: [CleanableItem] = []
        func add(_ url: URL, _ label: String, _ confidence: Confidence, _ reason: String) {
            guard context.policy.isAllowed(url), !related.contains(where: { $0.url == url }) else { return }
            related.append(CleanableItem(
                url: url,
                category: .appLeftovers,
                locationLabel: label,
                ownerName: app.name,
                ownerIdentifier: app.bundleIdentifier,
                sizeInBytes: DiskUsage.allocatedSize(of: url),
                lastModified: FS.modificationDate(url),
                confidence: confidence,
                reason: reason
            ))
        }

        for location in LibraryLocation.all {
            for entry in FS.children(of: context.library(location.relativePath)) {
                let entryName = entry.lastPathComponent
                switch location.candidate(for: entryName) {
                case .bundleID(let identifier):
                    let id = identifier.lowercased()
                    if id == bundleID || id.hasPrefix(bundleID + ".") {
                        add(entry, location.label, .high, "Named after \(app.name)'s identifier, \(app.bundleIdentifier).")
                    } else if location.isGroupContainers, let teamID, entryName.hasPrefix(teamID + ".") {
                        let confidence: Confidence = vendorHasOtherApps ? .low : .medium
                        add(entry, location.label, confidence, "Shared data from the same developer. Other apps from this developer may use it too.")
                    }
                case .name(let name):
                    if names.contains(Identifier.normalizedName(name)) {
                        add(entry, location.label, .medium, "Its name matches \(app.name).")
                    }
                case .ignore:
                    if location.isGroupContainers, let teamID, entryName.hasPrefix(teamID + "."), !Identifier.isApple(entryName) {
                        let confidence: Confidence = vendorHasOtherApps ? .low : .medium
                        add(entry, location.label, confidence, "Shared data from the same developer. Other apps from this developer may use it too.")
                    }
                }
            }
        }

        for entry in FS.children(of: context.library(LibraryLocation.preferencesByHost.relativePath))
        where entry.lastPathComponent.lowercased().hasPrefix(bundleID + ".") {
            add(entry, LibraryLocation.preferencesByHost.label, .high, "Per-Mac preferences for \(app.name).")
        }

        let appPath = app.url.standardizedFileURL.path
        for entry in FS.children(of: context.library(LibraryLocation.launchAgents.relativePath)) {
            guard let agent = LaunchAgent(url: entry) else { continue }
            let label = agent.identifier.lowercased()
            let pointsIntoApp = agent.programPath.map { $0.hasPrefix(appPath + "/") } ?? false
            if label == bundleID || label.hasPrefix(bundleID + ".") || pointsIntoApp {
                add(entry, LibraryLocation.launchAgents.label, .high, "Starts a helper from \(app.name) when you log in.")
            }
        }

        let appItem = CleanableItem(
            url: app.url,
            category: .appLeftovers,
            locationLabel: "Application",
            ownerName: app.name,
            ownerIdentifier: app.bundleIdentifier,
            sizeInBytes: DiskUsage.allocatedSize(of: app.url),
            lastModified: FS.modificationDate(app.url),
            confidence: .high,
            reason: "The app itself."
        )
        return UninstallPlan(app: app, appItem: appItem, relatedItems: related.sorted { $0.sizeInBytes > $1.sizeInBytes })
    }

    /// The developer's Team ID from the app's code signature, used to find shared group containers.
    static func teamIdentifier(ofAppAt url: URL) -> String? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let dictionary = information as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

/// Full Disk Access lets the app see data macOS otherwise hides, such as other apps' containers.
public enum FullDiskAccess {
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!

    /// Reads a file that only apps with Full Disk Access can open.
    public static func isGranted() -> Bool {
        let probes = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari/Bookmarks.plist").path
        ]
        for path in probes where FileManager.default.fileExists(atPath: path) {
            if let handle = FileHandle(forReadingAtPath: path) {
                try? handle.close()
                return true
            }
            return false
        }
        return false
    }
}
