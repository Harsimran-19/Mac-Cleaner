import AppKit
import CleanerKit
import SwiftUI

struct DuplicatesView: View {
    enum Mode: Hashable {
        case exact
        case similar
    }

    @Environment(AppModel.self) private var model
    @State private var mode: Mode = .exact

    var body: some View {
        @Bindable var finder = model.findSpace

        VStack(spacing: 0) {
            PageHeader(title: "Duplicates", subtitle: subtitle) {
                SearchPill(prompt: "Filter by name", text: $finder.duplicateSearch, width: 200)
                RescanPill(status: mode == .exact ? finder.duplicateStatus : finder.similarStatus) { rescan() }
            }
            .padding(.horizontal, 28)

            HStack(spacing: 10) {
                SegmentedPills(
                    options: [
                        PillOption(value: Mode.exact, title: "Exact copies",
                                   detail: finder.duplicateGroups.map { _ in Format.bytes(finder.duplicateReclaimable) }),
                        PillOption(value: Mode.similar, title: "Similar photos",
                                   detail: finder.similarGroups.map { _ in Format.bytes(finder.similarReclaimable) })
                    ],
                    selection: $mode
                )
                Spacer()
                if mode == .exact {
                    Text("In each group, keep").font(Theme.font(13)).foregroundStyle(Theme.inkSecondary)
                    MenuPill(
                        title: finder.keeperRule.title,
                        options: KeeperRule.allCases.map { PillOption(value: $0, title: $0.title) },
                        selection: Binding(
                            get: { finder.keeperRule },
                            set: { finder.keeperRule = $0; finder.scanDuplicates() }
                        )
                    )
                } else {
                    Text("How alike").font(Theme.font(13)).foregroundStyle(Theme.inkSecondary)
                    MenuPill(
                        title: finder.similarity.title,
                        options: PhotoSimilarity.allCases.map { PillOption(value: $0, title: $0.title) },
                        selection: Binding(
                            get: { finder.similarity },
                            set: { finder.similarity = $0; finder.scanSimilarPhotos() }
                        )
                    )
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 14)

            switch mode {
            case .exact: ExactCopiesList(finder: finder)
            case .similar: SimilarPhotosList(finder: finder)
            }
        }
    }

    private var subtitle: String {
        let finder = model.findSpace
        switch mode {
        case .exact:
            guard let groups = finder.duplicateGroups, finder.duplicateStatus == .done else {
                return "Identical copies of the same file in your folders"
            }
            let copies = groups.reduce(0) { $0 + $1.files.count - 1 }
            return "\(Format.count(copies, "extra copy", plural: "extra copies")) in \(Format.count(groups.count, "group")) · \(Format.bytes(finder.duplicateReclaimable)) you can free"
        case .similar:
            guard let groups = finder.similarGroups, finder.similarStatus == .done else {
                return "Bursts and retakes that look nearly the same"
            }
            let photos = groups.reduce(0) { $0 + $1.photos.count - 1 }
            return "\(Format.count(photos, "extra photo")) in \(Format.count(groups.count, "group")) · \(Format.bytes(finder.similarReclaimable)) you can free"
        }
    }

    private func rescan() {
        if mode == .exact {
            model.findSpace.scanDuplicates()
        } else {
            model.findSpace.scanSimilarPhotos()
        }
    }
}

// MARK: - Exact copies

private struct ExactCopiesList: View {
    let finder: FindSpaceModel

    var body: some View {
        if finder.duplicateGroups == nil || finder.duplicateStatus != .done {
            ScrollView {
                ScanStateCard(
                    glyph: "duplicates",
                    color: Theme.mint,
                    title: "Find files you have twice",
                    message: "Mac Cleaner compares the contents of the files in your folders, so only true copies are listed. One copy of every file always stays.",
                    status: finder.duplicateStatus,
                    start: { finder.scanDuplicates() }
                )
            }
            .padding(.horizontal, 28)
        } else if finder.visibleDuplicateGroups.isEmpty {
            ScrollView {
                EmptyStateCard(glyph: "check", color: Theme.mint, title: "No duplicates",
                               message: "None of the files in your folders has an exact copy.") { EmptyView() }
            }
            .padding(.horizontal, 28)
        } else {
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(finder.visibleDuplicateGroups) { group in
                            DuplicateGroupCard(finder: finder, group: group)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 96)
                }
                let selected = finder.selectedDuplicates
                SelectionBar(
                    count: selected.count,
                    noun: "copy",
                    plural: "copies",
                    bytes: selected.reduce(0) { $0 + $1.sizeInBytes },
                    note: "one copy of every file stays",
                    items: { finder.selectedDuplicates }
                ) { EmptyView() }
                .padding(.horizontal, 28)
                .padding(.bottom, 20)
            }
        }
    }
}

private struct DuplicateGroupCard: View {
    @Environment(AppModel.self) private var model
    let finder: FindSpaceModel
    let group: DuplicateGroup

    var body: some View {
        let files = finder.files(of: group)
        let kind = files[0].kind ?? .other
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconTile(glyph: kind.glyph, color: kind.tileColor, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(files[0].name)
                        .font(Theme.font(14.5, .bold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(files.count) identical copies · \(Format.bytes(group.sizePerCopy)) each")
                        .font(Theme.font(12))
                        .foregroundStyle(Theme.inkSecondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Format.bytes(group.reclaimableBytes)).font(Theme.font(14.5, .heavy))
                    Text(group.reclaimableBytes == 0 ? "clones share space" : "can be freed")
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.inkSecondary)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 58)

            ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                HairlineDivider()
                CopyRow(
                    file: file,
                    path: model.displayPath(file),
                    isKeeper: index == 0,
                    isSelected: finder.duplicateSelection.contains(file.id),
                    toggle: {
                        guard index > 0 else { return }
                        if finder.duplicateSelection.contains(file.id) {
                            finder.duplicateSelection.remove(file.id)
                        } else {
                            finder.duplicateSelection.insert(file.id)
                        }
                    },
                    keep: { finder.keep(file, in: group) }
                )
            }
        }
        .card(radius: 16)
    }
}

private struct CopyRow: View {
    @Environment(AppModel.self) private var model
    let file: CleanableItem
    let path: String
    let isKeeper: Bool
    let isSelected: Bool
    let toggle: () -> Void
    let keep: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            if isKeeper {
                ZStack {
                    Circle().strokeBorder(Theme.ink, lineWidth: 1.6).frame(width: 18, height: 18)
                    Circle().fill(Theme.ink).frame(width: 8, height: 8)
                }
                .frame(width: 20)
                .help("This copy stays")
            } else {
                Button(action: toggle) {
                    CheckboxBox(mark: isSelected ? .on : .off)
                }
                .buttonStyle(.plain)
                .frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(path)
                    .font(Theme.font(13, isKeeper ? .bold : .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("Modified \(Format.shortDate(file.lastModified))")
                    .font(Theme.font(11.5))
                    .foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 10)
            if isKeeper {
                StatusChip(text: "Keeps this", glyph: "check", tint: .green, foreground: Theme.green, background: Theme.mint)
            }
        }
        .padding(.leading, 40)
        .padding(.trailing, 18)
        .frame(height: 52)
        .contentShape(Rectangle())
        .onTapGesture { if !isKeeper { toggle() } }
        .contextMenu {
            if !isKeeper {
                Button("Keep This Copy Instead", action: keep)
            }
            Button("Show in Finder") { model.reveal(file.url) }
        }
    }
}

// MARK: - Similar photos

private struct SimilarPhotosList: View {
    let finder: FindSpaceModel

    var body: some View {
        if finder.similarGroups == nil || finder.similarStatus != .done {
            ScrollView {
                ScanStateCard(
                    glyph: "photo",
                    color: Theme.mint,
                    title: "Find bursts and retakes",
                    message: "Mac Cleaner looks for photos taken a few minutes apart that look nearly the same, and keeps the sharpest, best-lit one. Your Photos library is never touched.",
                    status: finder.similarStatus,
                    start: { finder.scanSimilarPhotos() }
                )
            }
            .padding(.horizontal, 28)
        } else if finder.similarGroups?.isEmpty ?? true {
            ScrollView {
                EmptyStateCard(glyph: "check", color: Theme.mint, title: "No similar photos",
                               message: "None of the photos in your folders look like retakes of each other.") { EmptyView() }
            }
            .padding(.horizontal, 28)
        } else {
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(spacing: 14) {
                        InfoBanner(text: "Mac Cleaner picks the sharpest, best-lit shot in each group to keep. Your Photos library is never touched; this only looks at image files in your folders.")
                        LazyVStack(spacing: 14) {
                            ForEach(visibleGroups) { group in
                                SimilarGroupCard(finder: finder, group: group)
                            }
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 96)
                }
                let selected = finder.selectedSimilarPhotos
                SelectionBar(
                    count: selected.count,
                    noun: "photo",
                    bytes: selected.reduce(0) { $0 + $1.sizeInBytes },
                    note: "the best shot in each group stays",
                    items: { finder.selectedSimilarPhotos }
                ) { EmptyView() }
                .padding(.horizontal, 28)
                .padding(.bottom, 20)
            }
        }
    }

    private var visibleGroups: [SimilarPhotoGroup] {
        let query = finder.duplicateSearch.trimmingCharacters(in: .whitespaces)
        return (finder.similarGroups ?? []).filter { group in
            query.isEmpty || group.photos.contains { $0.name.localizedCaseInsensitiveContains(query) || $0.locationLabel.localizedCaseInsensitiveContains(query) }
        }
    }
}

private struct SimilarGroupCard: View {
    @Environment(AppModel.self) private var model
    let finder: FindSpaceModel
    let group: SimilarPhotoGroup

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 170), spacing: 12)]

    var body: some View {
        let photos = finder.photos(of: group)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconTile(glyph: "photo", color: Theme.mint, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(photos))
                        .font(Theme.font(14.5, .bold))
                        .lineLimit(1)
                    Text(detail(photos))
                        .font(Theme.font(12))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Format.bytes(group.reclaimableBytes)).font(Theme.font(14.5, .heavy))
                    Text("can be freed").font(Theme.font(11.5)).foregroundStyle(Theme.inkSecondary)
                }
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    PhotoTile(
                        photo: photo,
                        isBest: index == 0,
                        isSelected: finder.similarSelection.contains(photo.id),
                        toggle: {
                            guard index > 0 else { return }
                            if finder.similarSelection.contains(photo.id) {
                                finder.similarSelection.remove(photo.id)
                            } else {
                                finder.similarSelection.insert(photo.id)
                            }
                        },
                        keep: { finder.keep(photo, in: group) }
                    )
                }
            }
        }
        .padding(18)
        .card(radius: 16)
    }

    private func title(_ photos: [CleanableItem]) -> String {
        let folder = photos[0].locationLabel.components(separatedBy: " › ").last ?? photos[0].locationLabel
        return "\(folder), \(Format.shortDate(photos.map { $0.lastModified ?? .distantPast }.min()))"
    }

    private func detail(_ photos: [CleanableItem]) -> String {
        let span = group.timeSpan
        let when: String
        if span < 1 {
            when = "taken at the same moment"
        } else if span < 120 {
            when = "taken within \(Int(span.rounded())) seconds"
        } else {
            when = "taken within \(Int((span / 60).rounded())) minutes"
        }
        return "\(photos.count) photos \(when) · \(photos[0].locationLabel)"
    }
}

private struct PhotoTile: View {
    @Environment(AppModel.self) private var model
    let photo: CleanableItem
    let isBest: Bool
    let isSelected: Bool
    let toggle: () -> Void
    let keep: () -> Void

    var body: some View {
        PhotoThumbnail(url: photo.url)
            .frame(height: 112)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isBest ? Theme.toggleOn : Theme.border, lineWidth: isBest ? 2.5 : 1)
            )
            .overlay(alignment: .topLeading) {
                Group {
                    if isBest {
                        HStack(spacing: 4) {
                            Glyph(name: "star", size: 12, tint: .green)
                            Text("Best shot").font(Theme.font(11.5, .bold)).foregroundStyle(Theme.green)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(Theme.mint, in: Capsule())
                    } else {
                        CheckboxBox(mark: isSelected ? .on : .off)
                    }
                }
                .padding(8)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)
            .help("\(photo.name)\n\(photo.reason)")
            .contextMenu {
                if !isBest {
                    Button("Keep This One Instead", action: keep)
                }
                Button("Open") { NSWorkspace.shared.open(photo.url) }
                Button("Show in Finder") { model.reveal(photo.url) }
            }
    }
}
