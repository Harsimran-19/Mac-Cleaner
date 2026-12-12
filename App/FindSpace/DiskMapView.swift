import AppKit
import CleanerKit
import SwiftUI

struct DiskMapView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem

    var body: some View {
        let finder = model.findSpace

        VStack(spacing: 0) {
            PageHeader(title: "Disk Map", subtitle: subtitle) {
                SegmentedPills(
                    options: FindSpaceModel.MapRoot.allCases.map { PillOption(value: $0, title: $0.title) },
                    selection: Binding(
                        get: { finder.mapRoot },
                        set: { root in
                            guard root != finder.mapRoot else { return }
                            finder.mapRoot = root
                            finder.scanDiskMap()
                        }
                    )
                )
                RescanPill(status: finder.mapStatus) { finder.scanDiskMap() }
            }
            .padding(.horizontal, 28)

            if finder.diskMap == nil || finder.mapStatus != .done {
                ScrollView {
                    ScanStateCard(
                        glyph: "diskmap",
                        color: Theme.sky,
                        title: "See what fills your Mac",
                        message: finder.mapRoot == .wholeDisk && !model.hasFullDiskAccess
                            ? "Turn on Full Disk Access in Settings first, so Mac Cleaner can measure every folder."
                            : "Mac Cleaner measures every folder and draws it as blocks: the bigger the block, the more space it uses.",
                        status: finder.mapStatus,
                        progressIsBytes: true,
                        start: { finder.scanDiskMap() }
                    )
                }
                .padding(.horizontal, 28)
            } else if let folder = finder.mapFolder {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        Breadcrumb(finder: finder, volumeName: model.volumeName)
                        TreemapView(folder: folder, selectedID: finder.mapSelection) { node in
                            finder.mapSelection = node.id
                        } open: { node in
                            finder.open(node)
                        }
                        MapLegend()
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .card(radius: 18)

                    if let node = finder.selectedMapNode {
                        MapDetailPanel(node: node, selection: $selection)
                            .frame(width: 290)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            }
        }
    }

    private var subtitle: String {
        let finder = model.findSpace
        guard let map = finder.diskMap, finder.mapStatus == .done else {
            return "Every folder drawn to scale. Click a block to look inside."
        }
        let place = finder.mapRoot == .home ? "Your home folder" : model.volumeName
        return "\(place) uses \(Format.bytes(map.size)). Click any block to look inside."
    }
}

// MARK: - Colors

enum MapGroup: CaseIterable {
    case appData
    case media
    case code
    case documents

    var title: String {
        switch self {
        case .appData: return "App data"
        case .media: return "Photos, video, music"
        case .code: return "Code"
        case .documents: return "Documents, downloads"
        }
    }

    var color: Color {
        switch self {
        case .appData: return Theme.lilac
        case .media: return Theme.sky
        case .code: return Theme.mint
        case .documents: return Theme.fog
        }
    }

    static let mediaNames: Set<String> = ["movies", "music", "pictures", "photos", "videos"]
    static let mediaExtensions: Set<String> = ["photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle"]
    static let appNames: Set<String> = [
        "library", "applications", "containers", "group containers", "application support", "caches", "logs",
        "mail", "cookies", "webkit", "saved application state", "private", "system", "usr", "opt", "cores", "var"
    ]
    static let codeNames: Set<String> = [
        "developer", "projects", "code", "src", "source", "repos", "github", "git", "workspace", "dev",
        "node_modules", "deriveddata", "coresimulator", "xcode", ".npm", ".gradle", ".cargo", "go", ".docker"
    ]

    static func of(_ node: DiskNode) -> MapGroup {
        let name = node.name.lowercased()
        let ext = node.url.pathExtension.lowercased()
        if ext == "app" || appNames.contains(name) { return .appData }
        if mediaNames.contains(name) || mediaExtensions.contains(ext) { return .media }
        if codeNames.contains(name) { return .code }
        if !node.isDirectory {
            switch FileKind.of(node.url) {
            case .video, .audio, .image: return .media
            default: return .documents
            }
        }
        return .documents
    }
}

// MARK: - Treemap

private struct TreemapView: View {
    let folder: DiskNode
    let selectedID: String?
    let select: (DiskNode) -> Void
    let open: (DiskNode) -> Void

    var body: some View {
        GeometryReader { geometry in
            let blocks = folder.children
            let remainder = folder.remainderSize
            let values = blocks.map { Double($0.size) } + [Double(remainder)]
            let rects = Treemap.layout(values, in: Treemap.Rect(x: 0, y: 0, width: geometry.size.width, height: geometry.size.height))

            ZStack(alignment: .topLeading) {
                ForEach(Array(blocks.enumerated()), id: \.element.id) { index, node in
                    let rect = rects[index]
                    Block(node: node, rect: rect, isSelected: node.id == selectedID)
                        .onTapGesture(count: 2) { open(node) }
                        .onTapGesture { select(node) }
                }
                if remainder > 0, let rect = rects.last, rect.area > 0 {
                    OtherFilesBlock(size: remainder, rect: rect)
                }
            }
        }
        .frame(minHeight: 360)
    }
}

private struct Block: View {
    let node: DiskNode
    let rect: Treemap.Rect
    let isSelected: Bool

    var body: some View {
        let gap = 2.5
        let width = max(0, rect.width - gap * 2)
        let height = max(0, rect.height - gap * 2)
        RoundedRectangle(cornerRadius: min(10, min(width, height) / 3), style: .continuous)
            .fill(MapGroup.of(node).color)
            .overlay(
                RoundedRectangle(cornerRadius: min(10, min(width, height) / 3), style: .continuous)
                    .strokeBorder(Theme.ink, lineWidth: isSelected ? 2 : 0)
            )
            .overlay(alignment: .topLeading) {
                if width > 74, height > 40 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(node.name)
                            .font(Theme.font(12.5, .bold))
                            .lineLimit(1)
                        Text(Format.bytes(node.size))
                            .font(Theme.font(11.5))
                            .foregroundStyle(Theme.inkSecondary)
                    }
                    .padding(10)
                }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .offset(x: rect.x + gap, y: rect.y + gap)
            .help("\(node.name), \(Format.bytes(node.size))")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(node.name), \(Format.bytes(node.size))")
            .accessibilityAddTraits(.isButton)
    }
}

private struct OtherFilesBlock: View {
    let size: Int64
    let rect: Treemap.Rect

    var body: some View {
        let gap = 2.5
        let width = max(0, rect.width - gap * 2)
        let height = max(0, rect.height - gap * 2)
        RoundedRectangle(cornerRadius: min(10, min(width, height) / 3), style: .continuous)
            .fill(Theme.fog.opacity(0.6))
            .overlay(alignment: .topLeading) {
                if width > 74, height > 40 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Smaller files").font(Theme.font(12.5, .semibold))
                        Text(Format.bytes(size)).font(Theme.font(11.5)).foregroundStyle(Theme.inkSecondary)
                    }
                    .padding(10)
                }
            }
            .frame(width: width, height: height)
            .offset(x: rect.x + gap, y: rect.y + gap)
            .help("Files too small to get a block of their own: \(Format.bytes(size))")
    }
}

private struct Breadcrumb: View {
    let finder: FindSpaceModel
    let volumeName: String

    var body: some View {
        HStack(spacing: 6) {
            Text(volumeName).foregroundStyle(Theme.inkSecondary)
            ForEach(Array(finder.mapPath.enumerated()), id: \.element.id) { index, node in
                Glyph(name: "chev", size: 11, tint: .muted)
                let isLast = index == finder.mapPath.count - 1
                Button {
                    finder.goUp(to: index)
                } label: {
                    Text(index == 0 ? rootTitle(node) : node.name)
                        .font(Theme.font(13, isLast ? .bold : .medium))
                        .foregroundStyle(isLast ? Theme.ink : Theme.inkSecondary)
                }
                .buttonStyle(.plain)
                .disabled(isLast)
            }
        }
        .font(Theme.font(13, .medium))
    }

    private func rootTitle(_ node: DiskNode) -> String {
        finder.mapRoot == .home ? "Home" : "Everything"
    }
}

private struct MapLegend: View {
    var body: some View {
        HStack(spacing: 16) {
            ForEach(MapGroup.allCases, id: \.self) { group in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(group.color).frame(width: 10, height: 10)
                    Text(group.title).font(Theme.font(12)).foregroundStyle(Theme.inkSecondary)
                }
            }
            Spacer()
            Text("Double-click a folder to open it")
                .font(Theme.font(11.5))
                .foregroundStyle(Theme.inkSecondary)
        }
    }
}

// MARK: - Details

private struct MapDetailPanel: View {
    @Environment(AppModel.self) private var model
    let node: DiskNode
    @Binding var selection: SidebarItem

    var body: some View {
        let cleanable = cleanableItems
        let safeBytes = cleanable.filter { $0.confidence == .high }.reduce(0) { $0 + $1.sizeInBytes }
        let reviewCategory = Dictionary(grouping: cleanable, by: \.category)
            .max { $0.value.reduce(0) { $0 + $1.sizeInBytes } < $1.value.reduce(0) { $0 + $1.sizeInBytes } }?.key

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconTile(glyph: node.isDirectory && !node.isPackage ? "folder" : (FileKind.of(node.url).glyph),
                         color: MapGroup.of(node).color, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.name).font(Theme.font(16, .heavy)).lineLimit(1)
                    Text(model.displayPath(node.url))
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            HStack(spacing: 10) {
                StatTile(value: Format.bytes(node.size), label: shareText, fill: Theme.softBlue)
                if model.report != nil {
                    StatTile(value: Format.bytes(safeBytes), label: "safe to clean", fill: Theme.mint.opacity(0.7))
                } else {
                    StatTile(value: "–", label: "scan to see what's safe", fill: Theme.fog.opacity(0.6))
                }
            }

            if !node.children.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    SectionLabel("Biggest inside")
                        .padding(.bottom, 6)
                    ForEach(node.children.prefix(4)) { child in
                        HairlineDivider()
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(child.name).font(Theme.font(13, .semibold)).lineLimit(1)
                                Spacer()
                                Text(Format.bytes(child.size)).font(Theme.font(13, .bold)).monospacedDigit()
                            }
                            FlatBar(fraction: node.size > 0 ? Double(child.size) / Double(node.size) : 0,
                                    color: Color(hex: 0x5CC896))
                                .frame(height: 5)
                        }
                        .padding(.vertical, 9)
                    }
                }
            }

            if let reviewCategory, safeBytes > 0 {
                HStack(alignment: .top, spacing: 8) {
                    Glyph(name: "shield", size: 15, tint: .green)
                    Text("Part of this can be cleaned safely. \(reviewCategory.title) shows exactly which parts and why.")
                        .font(Theme.font(12.5))
                        .foregroundStyle(Theme.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .background(Theme.mint.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            Spacer(minLength: 0)

            VStack(spacing: 8) {
                if let reviewCategory {
                    Button {
                        selection = .category(reviewCategory)
                    } label: {
                        Text("Review in \(reviewCategory.shortTitle)").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                }
                if node.isDirectory, !node.children.isEmpty, node.id != model.findSpace.mapFolder?.id {
                    Button {
                        model.findSpace.open(node)
                    } label: {
                        Text("Look Inside").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PillButtonStyle())
                }
                Button {
                    model.reveal(node.url)
                } label: {
                    PillLabel(title: "Show in Finder", glyph: "reveal").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle())
            }
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .top)
        .card(radius: 18)
    }

    /// Items from the last scan that live inside this folder.
    private var cleanableItems: [CleanableItem] {
        guard let report = model.report else { return [] }
        let base = node.url.standardizedFileURL.resolvingSymlinksInPath().path
        return report.items.filter { item in
            let path = item.url.standardizedFileURL.resolvingSymlinksInPath().path
            return path == base || path.hasPrefix(base + "/")
        }
    }

    private var shareText: String {
        guard let disk = model.diskStatus, disk.usedBytes > 0 else { return "of your Mac" }
        let share = Double(node.size) / Double(disk.usedBytes)
        return share < 0.01 ? "under 1% of used space" : "\(Int((share * 100).rounded()))% of used space"
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let fill: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(Theme.font(17, .heavy)).lineLimit(1).minimumScaleFactor(0.8)
            Text(label).font(Theme.font(11.5)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
