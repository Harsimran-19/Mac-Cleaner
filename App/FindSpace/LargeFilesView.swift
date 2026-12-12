import AppKit
import CleanerKit
import SwiftUI

struct LargeFilesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var finder = model.findSpace
        let files = finder.largeFiles ?? []
        let total = files.reduce(0) { $0 + $1.sizeInBytes }

        VStack(spacing: 0) {
            PageHeader(title: "Large & Old Files", subtitle: subtitle(count: files.count, total: total)) {
                SearchPill(prompt: "Filter files", text: $finder.largeSearch, width: 200)
                RescanPill(status: finder.largeStatus) { finder.scanLargeFiles() }
            }
            .padding(.horizontal, 28)

            if finder.largeFiles == nil || finder.largeStatus != .done {
                ScrollView {
                    filters(finder: finder)
                        .padding(.bottom, 14)
                    ScanStateCard(
                        glyph: "bigfile",
                        color: Theme.lilac,
                        title: "Find big files you've forgotten",
                        message: "Mac Cleaner looks through your own folders for files over \(Format.bytes(finder.largeMinimumSize)) you haven't opened in a while. Nothing is selected for you, and nothing is removed until you say so.",
                        status: finder.largeStatus,
                        start: { finder.scanLargeFiles() }
                    )
                }
                .padding(.horizontal, 28)
            } else if files.isEmpty {
                ScrollView {
                    filters(finder: finder)
                        .padding(.bottom, 14)
                    EmptyStateCard(
                        glyph: "check",
                        color: Theme.mint,
                        title: "No large, forgotten files",
                        message: "Nothing over \(Format.bytes(finder.largeMinimumSize)) matches. Try a smaller size or a shorter time."
                    ) { EmptyView() }
                }
                .padding(.horizontal, 28)
            } else {
                ZStack(alignment: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            filters(finder: finder)
                            KindBreakdown(totals: KindTotal.totals(of: files))
                            InfoBanner(text: "These are your own files, so nothing is ticked for you. Pick what you no longer need. Everything goes to the Trash first.")
                            FileList(finder: finder)
                        }
                        .padding(.horizontal, 28)
                        .padding(.bottom, 96)
                    }
                    let selected = finder.selectedLargeFiles
                    SelectionBar(
                        count: selected.count,
                        noun: "file",
                        bytes: selected.reduce(0) { $0 + $1.sizeInBytes },
                        items: { finder.selectedLargeFiles }
                    ) {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting(selected.map(\.url))
                        } label: {
                            PillLabel(title: "Show in Finder", glyph: "reveal")
                        }
                        .buttonStyle(PillButtonStyle())
                        .disabled(selected.isEmpty)
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    private func subtitle(count: Int, total: Int64) -> String {
        let finder = model.findSpace
        guard finder.largeFiles != nil, finder.largeStatus == .done else {
            return "Big files in your own folders that you haven't opened in a while"
        }
        let age = finder.largeUnusedMonths == 0 ? "" : " that you haven't opened in \(Self.monthsText(finder.largeUnusedMonths))"
        return "\(Format.count(count, "file")) over \(Format.bytes(finder.largeMinimumSize))\(age) · \(Format.bytes(total))"
    }

    static func monthsText(_ months: Int) -> String {
        switch months {
        case 12: return "a year"
        case 24: return "2 years"
        case 1: return "a month"
        default: return "\(months) months"
        }
    }

    @ViewBuilder
    private func filters(finder: FindSpaceModel) -> some View {
        let kinds = Set((finder.largeFiles ?? []).map { $0.kind ?? .other })

        HStack(spacing: 8) {
            MenuPill(
                glyph: "sliders",
                title: "Over \(Format.bytes(finder.largeMinimumSize))",
                options: FindSpaceModel.sizeChoices.map { PillOption(value: $0, title: "Over \(Format.bytes($0))") },
                selection: Binding(
                    get: { finder.largeMinimumSize },
                    set: { finder.largeMinimumSize = $0; finder.scanLargeFiles() }
                )
            )
            MenuPill(
                glyph: "clock",
                title: finder.largeUnusedMonths == 0 ? "Any time" : "Not opened in \(Self.monthsText(finder.largeUnusedMonths))",
                options: FindSpaceModel.ageChoices.map {
                    PillOption(value: $0, title: $0 == 0 ? "Any time" : "Not opened in \(Self.monthsText($0))")
                },
                selection: Binding(
                    get: { finder.largeUnusedMonths },
                    set: { finder.largeUnusedMonths = $0; finder.scanLargeFiles() }
                )
            )
            if !kinds.isEmpty {
                Rectangle().fill(Theme.divider).frame(width: 1, height: 22).padding(.horizontal, 4)
                FilterChip(title: "All", isSelected: finder.largeKind == nil) { finder.largeKind = nil }
                ForEach(FileKind.allCases.filter(kinds.contains), id: \.self) { kind in
                    FilterChip(title: kind.title, isSelected: finder.largeKind == kind) { finder.largeKind = kind }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// A bar split by kind of file, with a legend.
private struct KindBreakdown: View {
    let totals: [KindTotal]

    var body: some View {
        let sum = max(1, totals.reduce(0) { $0 + $1.bytes })
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geometry in
                HStack(spacing: 3) {
                    ForEach(totals) { total in
                        Capsule()
                            .fill(total.kind.chartColor)
                            .frame(width: max(6, (geometry.size.width - CGFloat(totals.count - 1) * 3) * CGFloat(total.bytes) / CGFloat(sum)))
                    }
                }
            }
            .frame(height: 10)
            HStack(spacing: 18) {
                ForEach(totals) { total in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(total.kind.chartColor).frame(width: 9, height: 9)
                        Text(total.kind.title).font(Theme.font(12.5)).foregroundStyle(Theme.inkSecondary)
                        Text(Format.bytes(total.bytes)).font(Theme.font(12.5, .bold))
                    }
                }
            }
        }
        .padding(18)
        .card(radius: 16)
    }
}

private struct FileList: View {
    @Environment(AppModel.self) private var model
    let finder: FindSpaceModel

    var body: some View {
        let files = finder.visibleLargeFiles
        VStack(spacing: 0) {
            HStack {
                Text("FILE").padding(.leading, 72)
                Spacer()
                Text("LAST OPENED").frame(width: 170, alignment: .trailing)
                Text("SIZE ↓").frame(width: 86, alignment: .trailing)
            }
            .font(Theme.font(11, .bold))
            .foregroundStyle(Theme.inkSecondary)
            .padding(.horizontal, 18)
            .frame(height: 36)
            HairlineDivider()

            LazyVStack(spacing: 0) {
                ForEach(files) { file in
                    LargeFileRow(file: file, isSelected: finder.largeSelection.contains(file.id)) {
                        if finder.largeSelection.contains(file.id) {
                            finder.largeSelection.remove(file.id)
                        } else {
                            finder.largeSelection.insert(file.id)
                        }
                    }
                    if file.id != files.last?.id { HairlineDivider() }
                }
            }
            if files.isEmpty {
                Text("No files match this filter.")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.inkSecondary)
                    .padding(24)
            }
        }
        .card(radius: 16)
    }
}

private struct LargeFileRow: View {
    @Environment(AppModel.self) private var model
    let file: CleanableItem
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        let kind = file.kind ?? .other
        HStack(spacing: 14) {
            Button(action: toggle) {
                CheckboxBox(mark: isSelected ? .on : .off)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSelected ? "Selected" : "Not selected")

            IconTile(glyph: kind.glyph, color: kind.tileColor, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .font(Theme.font(13.5, .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(file.locationLabel) · \(kind.singular)")
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            Text(Format.lastOpened(file.lastUsed))
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: 170, alignment: .trailing)
            Text(Format.bytes(file.sizeInBytes))
                .font(Theme.font(13.5, .bold))
                .monospacedDigit()
                .frame(width: 86, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .help(file.reason)
        .contextMenu {
            Button("Show in Finder") { model.reveal(file.url) }
            Button("Open") { NSWorkspace.shared.open(file.url) }
        }
    }
}
