import Foundation
import UniformTypeIdentifiers
#if canImport(CoreServices)
import CoreServices
#endif

/// What kind of file something is, for grouping personal files.
public enum FileKind: String, Codable, Sendable, CaseIterable {
    case video
    case diskImage
    case archive
    case audio
    case image
    case document
    case other

    public var title: String {
        switch self {
        case .video: return "Videos"
        case .diskImage: return "Disk images"
        case .archive: return "Archives"
        case .audio: return "Audio"
        case .image: return "Images"
        case .document: return "Documents"
        case .other: return "Other"
        }
    }

    public var singular: String {
        switch self {
        case .video: return "video"
        case .diskImage: return "disk image"
        case .archive: return "archive"
        case .audio: return "audio"
        case .image: return "image"
        case .document: return "document"
        case .other: return "file"
        }
    }

    static let diskImageExtensions: Set<String> = [
        "dmg", "iso", "img", "sparseimage", "sparsebundle", "vmdk", "vdi", "qcow2", "vhd", "vhdx", "toast"
    ]
    static let archiveExtensions: Set<String> = [
        "zip", "xip", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "7z", "rar", "zst", "lz4", "pkg", "mpkg"
    ]

    public static func of(_ url: URL) -> FileKind {
        let ext = url.pathExtension.lowercased()
        if diskImageExtensions.contains(ext) { return .diskImage }
        if archiveExtensions.contains(ext) { return .archive }
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .diskImage) { return .diskImage }
        if type.conforms(to: .archive) { return .archive }
        if type.conforms(to: .application) || type.conforms(to: .applicationBundle) { return .other }
        if type.conforms(to: .content) || type.conforms(to: .package) { return .document }
        return .other
    }
}

/// The folders in the home folder that hold the user's own files.
public enum PersonalFolders {
    static let excludedTopLevel: Set<String> = ["Library", "Applications"]

    /// Every visible folder directly in the home folder except Library and Applications,
    /// such as Desktop, Documents, Downloads, Movies, Music, Pictures and folders the user made.
    public static func defaultRoots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        FS.children(of: home)
            .filter { FS.isDirectory($0) && !excludedTopLevel.contains($0.lastPathComponent) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}

/// When the user last opened a file.
public enum LastUsed {
    /// The date Spotlight recorded when the file was last opened, if it has one.
    public static func spotlightDate(of url: URL) -> Date? {
        #if canImport(CoreServices)
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        let value = MDItemCopyAttribute(item, kMDItemLastUsedDate)
        return value as? Date
        #else
        return nil
        #endif
    }

    /// Spotlight's last-opened date, or else the later of when the file was changed and when it arrived in its folder.
    public static func bestDate(of url: URL, values: URLResourceValues?, useSpotlight: Bool = true) -> Date? {
        if useSpotlight, let date = spotlightDate(of: url) { return date }
        let dates = [values?.contentModificationDate, values?.addedToDirectoryDate].compactMap { $0 }
        return dates.max()
    }
}

/// Short, readable ages such as "8 months" or "2 years".
public enum RelativeAge {
    public static func describe(from date: Date, to now: Date = Date()) -> String {
        let days = max(0, Int(now.timeIntervalSince(date) / 86_400))
        if days < 1 { return "today" }
        if days < 14 { return days == 1 ? "1 day" : "\(days) days" }
        if days < 60 { return "\(days / 7) weeks" }
        if days < 365 { return "\(days / 30) months" }
        let years = days / 365
        return years == 1 ? "1 year" : "\(years) years"
    }
}

/// Walks the user's folders and visits each regular file, and each package as a whole.
/// Hidden files, symbolic links and anything the safety policy refuses are skipped.
struct PersonalFileWalker {
    static let skippedFolderNames: Set<String> = ["node_modules"]

    let roots: [URL]
    let policy: SafetyPolicy
    let category: CleanupCategory
    let keys: [URLResourceKey]

    /// Calls `visit` for every file. Stops early when the task is cancelled or `visit` returns false.
    func walk(progress: (@Sendable (Int) -> Void)? = nil, _ visit: (URL, URLResourceValues, _ isPackage: Bool) -> Bool) {
        let baseKeys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let allKeys = Array(Set(baseKeys + keys))
        let keySet = Set(allKeys)
        var visited = 0
        var seenRoots = Set<String>()

        for root in roots {
            let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
            guard seenRoots.insert(rootPath).inserted else { continue }
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: allKeys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else { continue }

            while let url = enumerator.nextObject() as? URL {
                visited += 1
                if visited % 500 == 0 {
                    if Task.isCancelled { return }
                    progress?(visited)
                }
                guard let values = try? url.resourceValues(forKeys: keySet),
                      values.isSymbolicLink != true else { continue }

                let isPackage = values.isPackage == true
                if values.isDirectory == true, !isPackage {
                    if Self.skippedFolderNames.contains(url.lastPathComponent) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard values.isRegularFile == true || isPackage,
                      policy.isAllowed(url, category: category) else { continue }
                if !visit(url, values, isPackage) { return }
            }
        }
        progress?(visited)
    }
}

extension URL {
    /// The folder a file is in, relative to the home folder, such as "Music › Recordings".
    func folderLabel(home: URL) -> String {
        let folder = deletingLastPathComponent()
        guard let relative = folder.path(relativeTo: home) else { return folder.path }
        return relative.split(separator: "/").joined(separator: " › ")
    }

    /// The part of the path below `base`, or nil when it isn't inside it.
    /// Tries the paths as given and with symbolic links resolved, such as /var and /private/var.
    func path(relativeTo base: URL) -> String? {
        let pairs = [
            (standardizedFileURL.path, base.standardizedFileURL.path),
            (resolvingSymlinksInPath().path, base.resolvingSymlinksInPath().path)
        ]
        for (path, basePath) in pairs where path.hasPrefix(basePath + "/") {
            return String(path.dropFirst(basePath.count + 1))
        }
        return nil
    }
}
