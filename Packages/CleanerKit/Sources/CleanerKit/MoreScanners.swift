import Foundation

/// Copies of attachments that Mail saved when the user opened them.
public struct MailAttachmentScanner: CleanupScanner {
    public let category = CleanupCategory.mailAttachments

    static let folders = [
        "Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
        "Library/Mail Downloads"
    ]

    public init() {}

    public func scan(_ context: ScanContext) -> [CleanableItem] {
        var items: [CleanableItem] = []
        for folder in Self.folders {
            for entry in FS.children(of: context.home.appendingPathComponent(folder)) {
                guard context.policy.isAllowed(entry, category: category) else { continue }
                let size = DiskUsage.allocatedSize(of: entry)
                guard size > 0 else { continue }

                var confidence = Confidence.high
                var reason = "A copy Mail saved when you opened this attachment. The attachment stays in your email, and Mail saves a new copy if you open it again."
                if Self.wasEdited(entry) {
                    confidence = .low
                    reason = "You changed this attachment after opening it from Mail, so your changes may only be saved here. Check it before removing."
                } else if context.isRecentlyActive(entry) {
                    confidence = .medium
                    reason += " You opened it in the last few days."
                }

                items.append(CleanableItem(
                    url: entry,
                    category: category,
                    locationLabel: "Mail Downloads",
                    ownerName: Self.attachmentName(entry),
                    ownerIdentifier: nil,
                    sizeInBytes: size,
                    lastModified: FS.latestActivity(entry),
                    confidence: confidence,
                    reason: reason
                ))
            }
        }
        return items
    }

    /// Mail puts each attachment in a folder with a random name. Show the attachment's own name instead.
    static func attachmentName(_ entry: URL) -> String {
        guard FS.isDirectory(entry) else { return entry.lastPathComponent }
        let files = FS.children(of: entry)
        if files.count == 1 { return files[0].lastPathComponent }
        if let first = files.first { return "\(first.lastPathComponent) and \(files.count - 1) more" }
        return entry.lastPathComponent
    }

    /// True when a file was changed well after Mail saved it.
    static func wasEdited(_ entry: URL) -> Bool {
        let files = FS.isDirectory(entry) ? FS.children(of: entry) : [entry]
        return files.contains { file in
            guard let values = try? file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]),
                  let created = values.creationDate,
                  let modified = values.contentModificationDate else { return false }
            return modified.timeIntervalSince(created) > 120
        }
    }
}

/// iPhone and iPad backups that Finder made on this Mac. Never selected automatically.
public struct DeviceBackupScanner: CleanupScanner {
    public let category = CleanupCategory.backups

    static let folder = "Library/Application Support/MobileSync/Backup"
    static let staleAge: TimeInterval = 365 * 86_400

    struct Backup {
        let url: URL
        let deviceID: String
        let deviceName: String
        let date: Date?
    }

    public init() {}

    public func scan(_ context: ScanContext) -> [CleanableItem] {
        let backups = FS.children(of: context.home.appendingPathComponent(Self.folder))
            .filter { FS.isDirectory($0) && context.policy.isAllowed($0, category: category) }
            .map(Self.read)

        var items: [CleanableItem] = []
        for (_, sameDevice) in Dictionary(grouping: backups, by: \.deviceID) {
            let newestFirst = sameDevice.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            for (index, backup) in newestFirst.enumerated() {
                let size = DiskUsage.allocatedSize(of: backup.url)
                guard size > 0 else { continue }
                let confidence: Confidence
                let reason: String
                if index > 0 {
                    confidence = .medium
                    let newer = newestFirst[0].date.map { " from \(Self.dayFormatter.string(from: $0))" } ?? ""
                    reason = "An older backup. A newer backup of this \(backup.deviceName)\(newer) is also on this Mac."
                } else if let date = backup.date, context.now.timeIntervalSince(date) > Self.staleAge {
                    confidence = .medium
                    reason = "This backup is \(RelativeAge.describe(from: date, to: context.now)) old. If you still use this \(backup.deviceName), make a fresh backup before removing it."
                } else {
                    confidence = .low
                    reason = "This is the only recent backup of this \(backup.deviceName) on your Mac. Remove it only if the device backs up to iCloud or you no longer have it."
                }
                items.append(CleanableItem(
                    url: backup.url,
                    category: category,
                    locationLabel: "iPhone and iPad backups",
                    ownerName: backup.deviceName,
                    ownerIdentifier: nil,
                    sizeInBytes: size,
                    lastModified: backup.date,
                    confidence: confidence,
                    reason: reason
                ))
            }
        }
        return items
    }

    static func read(_ url: URL) -> Backup {
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
        // Archived backups are named "<device id>-<date>".
        let folderID = url.lastPathComponent.split(separator: "-").first.map(String.init) ?? url.lastPathComponent
        let deviceID = (info["Unique Identifier"] as? String ?? info["Target Identifier"] as? String ?? folderID).lowercased()
        let name = info["Device Name"] as? String ?? info["Display Name"] as? String ?? info["Product Name"] as? String ?? "device"
        return Backup(url: url, deviceID: deviceID, deviceName: name, date: info["Last Backup Date"] as? Date ?? FS.modificationDate(url))
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}

/// What CoreSimulator says about one simulator.
public struct SimulatorDevice: Sendable, Equatable {
    public let udid: String
    public let name: String
    /// For example "iOS 17.2".
    public let runtime: String
    public let isAvailable: Bool
    public let lastBootedAt: Date?

    public init(udid: String, name: String, runtime: String, isAvailable: Bool, lastBootedAt: Date?) {
        self.udid = udid
        self.name = name
        self.runtime = runtime
        self.isAvailable = isAvailable
        self.lastBootedAt = lastBootedAt
    }
}

/// Xcode simulators that can't start anymore or haven't been used in months.
public struct SimulatorScanner: CleanupScanner {
    public let category = CleanupCategory.developer
    /// Returns the simulators Xcode knows about, or nil when Xcode isn't installed.
    let listDevices: @Sendable () -> [SimulatorDevice]?
    public var unusedFor: TimeInterval = 182 * 86_400

    public init(listDevices: @escaping @Sendable () -> [SimulatorDevice]? = { SimulatorScanner.installedDevices() }) {
        self.listDevices = listDevices
    }

    public func scan(_ context: ScanContext) -> [CleanableItem] {
        let folders = FS.children(of: context.library("Developer/CoreSimulator/Devices")).filter { FS.isDirectory($0) }
        guard !folders.isEmpty else { return [] }
        let known = listDevices()
        let byID = Dictionary((known ?? []).map { ($0.udid.uppercased(), $0) }, uniquingKeysWith: { first, _ in first })

        var items: [CleanableItem] = []
        for folder in folders {
            guard context.policy.isAllowed(folder) else { continue }
            let udid = folder.lastPathComponent.uppercased()
            let device = byID[udid]
            let confidence: Confidence
            let reason: String

            if known == nil {
                confidence = .medium
                reason = "Xcode isn't installed on this Mac, so this simulator can't run."
            } else if let device, !device.isAvailable {
                confidence = .high
                reason = "Its \(device.runtime) runtime is no longer installed, so this simulator can't start anymore."
            } else if let device {
                let lastUsed = device.lastBootedAt ?? FS.latestActivity(folder)
                guard let lastUsed, context.now.timeIntervalSince(lastUsed) > unusedFor else { continue }
                confidence = .medium
                reason = "You haven't opened it in \(RelativeAge.describe(from: lastUsed, to: context.now)). Xcode can create it again, but the test apps and data inside it would be gone."
            } else {
                confidence = .medium
                reason = "Xcode no longer lists this simulator, so it is probably left over from an older Xcode."
            }

            let size = DiskUsage.allocatedSize(of: folder)
            guard size > 0 else { continue }
            items.append(CleanableItem(
                url: folder,
                category: category,
                locationLabel: "Simulators",
                ownerName: device.map { "\($0.name), \($0.runtime)" } ?? Self.nameFromPlist(folder) ?? "Simulator",
                ownerIdentifier: nil,
                sizeInBytes: size,
                lastModified: device?.lastBootedAt ?? FS.modificationDate(folder),
                confidence: confidence,
                reason: reason
            ))
        }
        return items
    }

    static func nameFromPlist(_ folder: URL) -> String? {
        (NSDictionary(contentsOf: folder.appendingPathComponent("device.plist")) as? [String: Any])?["name"] as? String
    }

    /// Asks Xcode's simctl for its simulators. Never runs xcrun, which can pop up an install prompt.
    public static func installedDevices() -> [SimulatorDevice]? {
        let output = Shell.run("/usr/bin/xcode-select", ["-p"]) ?? ""
        let developerDir = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !developerDir.isEmpty else { return nil }
        let simctl = URL(fileURLWithPath: developerDir).appendingPathComponent("usr/bin/simctl").path
        guard FileManager.default.isExecutableFile(atPath: simctl),
              let json = Shell.run(simctl, ["list", "devices", "--json"]) else { return nil }
        return parseDeviceList(Data(json.utf8))
    }

    /// Reads the output of `simctl list devices --json`.
    static func parseDeviceList(_ data: Data) -> [SimulatorDevice]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let runtimes = root["devices"] as? [String: [[String: Any]]] else { return nil }
        let isoFormatter = ISO8601DateFormatter()
        var devices: [SimulatorDevice] = []
        for (runtimeID, list) in runtimes {
            let runtime = runtimeName(runtimeID)
            for entry in list {
                guard let udid = entry["udid"] as? String else { continue }
                devices.append(SimulatorDevice(
                    udid: udid,
                    name: entry["name"] as? String ?? "Simulator",
                    runtime: runtime,
                    isAvailable: entry["isAvailable"] as? Bool ?? true,
                    lastBootedAt: (entry["lastBootedAt"] as? String).flatMap { isoFormatter.date(from: $0) }
                ))
            }
        }
        return devices
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-17-2" becomes "iOS 17.2".
    static func runtimeName(_ identifier: String) -> String {
        let short = identifier.components(separatedBy: "SimRuntime.").last ?? identifier
        var parts = short.split(separator: "-").map(String.init)
        guard parts.count > 1 else { return short }
        let platform = parts.removeFirst()
        return "\(platform) \(parts.joined(separator: "."))"
    }
}

/// Runs a command-line tool and returns what it printed, or nil when it fails or takes too long.
enum Shell {
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 20) -> String? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }

        // Read while the tool runs, so a full pipe never blocks it.
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.data = output.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: box.data, encoding: .utf8)
    }
}
