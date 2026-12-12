import AppKit
import CleanerKit
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem

    private let columns = Array(repeating: GridItem(.flexible(minimum: 136), spacing: 14), count: 4)

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Overview", subtitle: subtitle) {
                ScanPill()
            }
            .padding(.horizontal, 28)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 18) {
                        hero
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        DiskCard(
                            status: model.diskStatus,
                            volumeName: model.volumeName,
                            reclaimable: model.report == nil ? 0 : model.selectedSize()
                        )
                        .frame(width: 312)
                        .frame(maxHeight: .infinity)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    if model.report != nil {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("Where the space is")
                                .font(Theme.font(17, .bold))
                            Text(Format.count(CleanupCategory.cleanupCategories.count, "category", plural: "categories"))
                                .font(Theme.font(13))
                                .foregroundStyle(Theme.inkSecondary)
                        }
                        .padding(.top, 28)
                        .padding(.bottom, 14)

                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(CleanupCategory.cleanupCategories) { category in
                                CategoryCard(category: category) {
                                    selection = .category(category)
                                }
                            }
                        }

                        let largest = model.largestItems(limit: 3)
                        if !largest.isEmpty {
                            LargestItemsCard(items: largest) { item in
                                selection = .category(item.category)
                            }
                            .padding(.top, 18)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
        }
    }

    private var subtitle: String {
        if model.phase == .scanning { return "Scanning your Mac…" }
        guard let date = model.lastScanDate else { return "No scan yet" }
        return "Last scanned \(Format.dayAndTime(date))"
    }

    @ViewBuilder
    private var hero: some View {
        if model.phase == .scanning {
            ScanningCard()
        } else if model.report == nil {
            WelcomeCard()
        } else {
            ReclaimCard(selection: $selection)
        }
    }
}

// MARK: - Hero cards

private struct WelcomeCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 28) {
            BrandMark(size: 120)
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel("Ready when you are")
                Text("Find space you can safely free up")
                    .font(Theme.font(28, .heavy))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                Text("Mac Cleaner looks for data left behind by apps you removed, caches, logs, developer files and old installers. Nothing is removed until you review it, and everything goes to the Trash first.")
                    .font(Theme.font(14))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                Button {
                    Task { await model.scan() }
                } label: {
                    PillLabel(title: "Scan my Mac", glyph: "search", tint: .white)
                }
                .buttonStyle(PillButtonStyle(kind: .primary, large: true))
                .keyboardShortcut(.defaultAction)
                .disabled(model.phase != .idle)
                .padding(.top, 20)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card()
    }
}

private struct ScanningCard: View {
    var body: some View {
        HStack(spacing: 28) {
            MistSpinner(size: 96, lineWidth: 12)
                .padding(20)
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel("Scanning")
                Text("Looking through your Mac")
                    .font(Theme.font(28, .heavy))
                    .padding(.top, 8)
                Text("Checking Library folders, caches, logs, developer files and your Downloads. This usually takes under a minute.")
                    .font(Theme.font(14))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card()
    }
}

private struct ReclaimCard: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem
    @State private var isConfirming = false

    var body: some View {
        let selectedCount = model.selectedItems().count
        let selectedSize = model.selectedSize()
        let totalCount = CleanupCategory.cleanupCategories.reduce(0) { $0 + model.visibleItems(in: $1).count }

        HStack(spacing: 30) {
            ReclaimRing(
                segments: CleanupCategory.cleanupCategories.map {
                    RingSegment(id: $0.rawValue, color: $0.chartColor, value: Double(model.selectedSize(in: $0)))
                },
                bytes: selectedSize
            )
            .frame(width: 168, height: 168)

            VStack(alignment: .leading, spacing: 0) {
                SectionLabel("Scan complete")
                Text(verbatim: totalCount == 0 ? "All clean" : "Your Mac can breathe again")
                    .font(Theme.font(30, .heavy))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                Text(description(selectedCount: selectedCount, totalCount: totalCount))
                    .font(Theme.font(14))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)

                if totalCount > 0 {
                    HStack(spacing: 10) {
                        Button {
                            isConfirming = true
                        } label: {
                            PillLabel(title: "Move to Trash…", glyph: "trash", tint: .white)
                        }
                        .buttonStyle(PillButtonStyle(kind: .primary, large: true))
                        .disabled(selectedCount == 0 || model.phase != .idle)

                        Button {
                            selection = .category(model.firstCategoryWithItems())
                        } label: {
                            PillLabel(title: "Review items", glyph: "review")
                        }
                        .buttonStyle(PillButtonStyle(kind: .secondary, large: true))
                    }
                    .padding(.top, 20)
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card()
        .confirmationDialog(
            "Move \(Format.count(selectedCount, "item")) to the Trash?",
            isPresented: $isConfirming
        ) {
            Button("Move to Trash", role: .destructive) {
                Task { await model.cleanSelection() }
            }
        } message: {
            Text("This frees about \(Format.bytes(selectedSize)) once you empty the Trash. Until then you can put everything back from History.")
        }
    }

    private func description(selectedCount: Int, totalCount: Int) -> String {
        if totalCount == 0 {
            return "Mac Cleaner didn't find anything worth removing. Scan again after you uninstall apps or every few weeks."
        }
        if selectedCount == 0 {
            return "Nothing is selected yet. Review each section and tick what you want to remove. Everything goes to the Trash, so you can put it back."
        }
        return "\(Format.count(selectedCount, "item")) \(selectedCount == 1 ? "is" : "are") selected. Only items Mac Cleaner is sure about are ticked for you. Everything goes to the Trash, so you can put it back."
    }
}

// MARK: - Ring

struct RingSegment: Identifiable {
    let id: String
    let color: Color
    let value: Double
}

/// A flat donut: one solid colour per category, no gradients.
struct ReclaimRing: View {
    let segments: [RingSegment]
    let bytes: Int64
    var lineWidth: CGFloat = 20

    private struct Arc: Identifiable {
        let id: String
        let color: Color
        let start: Double
        let end: Double
    }

    private var arcs: [Arc] {
        let visible = segments.filter { $0.value > 0 }
        let total = visible.reduce(0) { $0 + $1.value }
        guard total > 0 else { return [] }
        let gap = visible.count > 1 ? 0.008 : 0
        var start = 0.0
        return visible.map { segment -> Arc in
            let length = segment.value / total
            defer { start += length }
            let end = max(start, start + length - gap)
            return Arc(id: segment.id, color: segment.color, start: start, end: end)
        }
    }

    var body: some View {
        let parts = Format.bytesParts(bytes)
        ZStack {
            Circle()
                .stroke(Theme.fog, lineWidth: lineWidth)
            ForEach(arcs) { arc in
                Circle()
                    .trim(from: arc.start, to: arc.end)
                    .stroke(arc.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(parts.number)
                        .font(Theme.font(34, .heavy))
                    Text(parts.unit)
                        .font(Theme.font(15, .bold))
                }
                Text("ready to free")
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.inkSecondary)
            }
            .foregroundStyle(Theme.ink)
        }
        .padding(lineWidth / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Format.bytes(bytes)) ready to free")
    }
}

// MARK: - Disk

struct DiskCard: View {
    let status: DiskStatus?
    let volumeName: String
    let reclaimable: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                IconTile(glyph: "drive", color: Theme.fog, size: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(volumeName)
                        .font(Theme.font(15, .bold))
                        .lineLimit(1)
                    if let status {
                        Text("\(Format.bytes(status.totalBytes)) total")
                            .font(Theme.font(12.5))
                            .foregroundStyle(Theme.inkSecondary)
                    }
                }
            }

            if let status {
                let reclaim = min(reclaimable, status.usedBytes)
                let otherUsed = status.usedBytes - reclaim
                DiskBar(total: status.totalBytes, used: otherUsed, reclaim: reclaim)
                    .frame(height: 12)
                    .padding(.top, 18)

                VStack(spacing: 9) {
                    legendRow(color: Theme.diskUsed, label: "Used by your files and apps", value: otherUsed)
                    legendRow(color: Theme.reclaim, label: "Can be freed now", value: reclaim)
                    legendRow(color: Color.white, label: "Available", value: status.availableBytes, outlined: true)
                }
                .padding(.top, 16)

                Spacer(minLength: 16)

                HStack(spacing: 8) {
                    Glyph(name: "sparkle", size: 16, tint: .green)
                    Text(verbatim: reclaim > 0
                         ? "\(Format.bytes(status.availableBytes + reclaim)) available after cleaning"
                         : "\(Format.bytes(status.availableBytes)) available")
                        .font(Theme.font(13, .semibold))
                        .foregroundStyle(Theme.green)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .background(Theme.mint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Text("Disk space isn't available right now.")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.inkSecondary)
                    .padding(.top, 16)
                Spacer(minLength: 0)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    private func legendRow(color: Color, label: String, value: Int64, outlined: Bool = false) -> some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(outlined ? Theme.controlBorder : Color.clear)
                )
                .frame(width: 10, height: 10)
            Text(label)
                .font(Theme.font(13))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(Format.bytes(value))
                .font(Theme.font(13, .bold))
                .monospacedDigit()
        }
    }
}

private struct DiskBar: View {
    let total: Int64
    let used: Int64
    let reclaim: Int64

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let scale = total > 0 ? width / CGFloat(total) : 0
            HStack(spacing: 0) {
                Rectangle().fill(Theme.diskUsed).frame(width: CGFloat(used) * scale)
                Rectangle().fill(Theme.reclaim).frame(width: CGFloat(reclaim) * scale)
                Spacer(minLength: 0)
            }
            .frame(width: width)
            .background(Theme.fog)
            .clipShape(Capsule())
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Categories

private struct CategoryCard: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let items = model.visibleItems(in: category)
        let total = model.totalSize(in: category)
        let selected = model.selectedSize(in: category)

        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    IconTile(glyph: category.glyph, color: category.tileColor, size: 46)
                    Spacer()
                    Glyph(name: "chev", size: 14, tint: .muted)
                }
                Text(category.title)
                    .font(Theme.font(14, .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 18)
                Text(Format.bytes(total))
                    .font(Theme.font(26, .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 6)
                FlatBar(fraction: total > 0 ? Double(selected) / Double(total) : 0, color: category.chartColor)
                    .frame(height: 5)
                    .padding(.top, 12)
                Text(caption(count: items.count, selected: selected))
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(2, reservesSpace: true)
                    .padding(.top, 10)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 18, stroke: isHovered ? Theme.controlBorder : Theme.border)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(category.title), \(Format.bytes(total))")
    }

    private func caption(count: Int, selected: Int64) -> String {
        if count == 0 { return "Nothing found" }
        if selected == 0 { return "\(Format.count(count, "item")) · nothing selected" }
        return "\(Format.count(count, "item")) · \(Format.bytes(selected)) selected"
    }
}

private struct LargestItemsCard: View {
    @Environment(AppModel.self) private var model
    let items: [CleanableItem]
    let onOpen: (CleanableItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Largest items")
                    .font(Theme.font(15, .bold))
                Text("across all categories")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.inkSecondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)

            ForEach(items) { item in
                HairlineDivider()
                    .padding(.horizontal, 20)
                Button {
                    onOpen(item)
                } label: {
                    HStack(spacing: 12) {
                        IconTile(glyph: item.category.glyph, color: item.category.tileColor, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(item.ownerName) · \(item.locationLabel.lowercased())")
                                .font(Theme.font(13.5, .semibold))
                                .lineLimit(1)
                            Text(model.displayPath(item))
                                .font(Theme.font(12))
                                .foregroundStyle(Theme.inkSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 12)
                        ConfidenceBadge(confidence: item.confidence)
                        Text(Format.bytes(item.sizeInBytes))
                            .font(Theme.font(13.5, .bold))
                            .monospacedDigit()
                            .frame(width: 80, alignment: .trailing)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.reason)
            }
            Spacer(minLength: 6)
        }
        .card()
    }
}

// MARK: - Scan button

struct ScanPill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            Task { await model.scan() }
        } label: {
            if model.phase == .scanning {
                HStack(spacing: 8) {
                    MistSpinner(size: 14, lineWidth: 2)
                    Text("Scanning…")
                }
            } else {
                PillLabel(title: model.report == nil ? "Scan" : "Scan Again", glyph: "search")
            }
        }
        .buttonStyle(PillButtonStyle())
        .disabled(model.phase != .idle)
    }
}
