import Foundation
#if canImport(AppKit)
import AppKit
#endif

public struct InstalledApp: Hashable, Sendable, Identifiable {
    public var id: String { url.path }
    public let name: String
    public let bundleIdentifier: String
    public let url: URL
    public let version: String?
    public let executableName: String?

    public init(name: String, bundleIdentifier: String, url: URL, version: String? = nil, executableName: String? = nil) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.url = url
        self.version = version
        self.executableName = executableName
    }

    public var isApple: Bool { Identifier.isApple(bundleIdentifier) }

    /// Reads an app bundle's Info.plist. Nil when the bundle has no identifier.
    public static func load(from url: URL) -> InstalledApp? {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plistURL) as? [String: Any],
              let identifier = info["CFBundleIdentifier"] as? String,
              !identifier.isEmpty else { return nil }
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String)
        return InstalledApp(
            name: name,
            bundleIdentifier: identifier,
            url: url,
            version: version,
            executableName: info["CFBundleExecutable"] as? String
        )
    }
}

/// Whether an identifier belongs to something still on the Mac.
public enum Ownership: Equatable, Sendable {
    case installed(String)
    case sameVendor(String)
    case none
}

/// Everything the scanners need to know about installed apps.
public struct InstalledAppIndex: Sendable {
    public let apps: [InstalledApp]
    private let bundleIDs: Set<String>
    private let normalizedNames: Set<String>
    private let vendorPrefixes: Set<String>
    private let vendorTokens: Set<String>

    public init(apps: [InstalledApp], additionalBundleIDs: Set<String> = []) {
        self.apps = apps
        let ids = Set(apps.map { $0.bundleIdentifier.lowercased() }).union(additionalBundleIDs.map { $0.lowercased() })
        bundleIDs = ids
        var names = Set<String>()
        for app in apps {
            names.insert(Identifier.normalizedName(app.name))
            names.insert(Identifier.normalizedName(app.url.deletingPathExtension().lastPathComponent))
            if let executable = app.executableName {
                names.insert(Identifier.normalizedName(executable))
            }
        }
        names.remove("")
        normalizedNames = names
        vendorPrefixes = Set(ids.compactMap(Identifier.vendorPrefix)).subtracting(Identifier.genericVendors)
        vendorTokens = Set(
            ids.filter { id in Identifier.vendorPrefix(id).map { !Identifier.genericVendors.contains($0) } ?? false }
                .compactMap(Identifier.vendorToken)
                .filter { $0.count >= 3 }
        )
    }

    public func ownership(ofIdentifier identifier: String) -> Ownership {
        let id = identifier.lowercased()
        if bundleIDs.contains(id) { return .installed(id) }
        // Helpers and extensions ("com.foo.app.helper") and parents of installed helpers.
        for installed in bundleIDs where id.hasPrefix(installed + ".") || installed.hasPrefix(id + ".") {
            return .installed(installed)
        }
        if let vendor = Identifier.vendorPrefix(id), vendorPrefixes.contains(vendor) {
            return .sameVendor(vendor)
        }
        return .none
    }

    /// Whether a plain folder name, such as "Slack" or "Google", matches an installed app or developer.
    public func isInstalled(named name: String) -> Bool {
        let normalized = Identifier.normalizedName(name)
        guard !normalized.isEmpty else { return true }
        if normalizedNames.contains(normalized) || vendorTokens.contains(normalized) { return true }
        guard normalized.count >= 4 else { return false }
        for appName in normalizedNames where appName.count >= 4 {
            if appName.hasPrefix(normalized) || normalized.hasPrefix(appName) { return true }
        }
        return false
    }
}

/// Finds installed apps.
public enum AppDiscovery {
    public static func defaultSearchRoots(home: URL) -> [URL] {
        [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Library/CoreServices"),
            URL(fileURLWithPath: "/Library/Application Support"),
            home.appendingPathComponent("Applications")
        ]
    }

    /// Apps the user can uninstall: /Applications and ~/Applications, without Apple's apps.
    public static func userApplications(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [InstalledApp] {
        let roots = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        return discoverApps(in: roots, maxDepth: 2)
            .filter { !$0.isApple }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Builds the index used by a scan: apps in the usual folders, apps Spotlight knows anywhere
    /// (including external drives), and the identifiers of running processes.
    public static func buildIndex(home: URL, runningBundleIDs: Set<String>, useSpotlight: Bool = true) -> InstalledAppIndex {
        var apps = discoverApps(in: defaultSearchRoots(home: home), maxDepth: 3)
        if useSpotlight {
            let known = Set(apps.map(\.url.path))
            for url in spotlightApplicationURLs() where !known.contains(url.path) {
                if let app = InstalledApp.load(from: url) { apps.append(app) }
            }
        }
        return InstalledAppIndex(apps: apps, additionalBundleIDs: runningBundleIDs)
    }

    public static func discoverApps(in roots: [URL], maxDepth: Int) -> [InstalledApp] {
        var result: [InstalledApp] = []
        var seen = Set<String>()
        func visit(_ folder: URL, depth: Int) {
            for child in FS.children(of: folder) {
                if child.pathExtension == "app" {
                    guard seen.insert(child.standardizedFileURL.path).inserted else { continue }
                    if let app = InstalledApp.load(from: child) { result.append(app) }
                } else if depth < maxDepth, FS.isDirectory(child),
                          (try? child.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true,
                          (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true {
                    visit(child, depth: depth + 1)
                }
            }
        }
        for root in roots { visit(root, depth: 1) }
        return result
    }

    /// Every application bundle Spotlight has indexed, except those in the Trash.
    static func spotlightApplicationURLs(timeout: TimeInterval = 15) -> [URL] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["kMDItemContentType == 'com.apple.application-bundle'"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }

        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()

        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(separator: "\n")
            .map { URL(fileURLWithPath: String($0)) }
            .filter { !$0.path.contains("/.Trash/") && !$0.path.contains("/.Trashes/") }
    }

    #if canImport(AppKit)
    /// Identifiers of running apps, so their files are never treated as leftovers.
    public static func runningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
    }
    #endif
}
