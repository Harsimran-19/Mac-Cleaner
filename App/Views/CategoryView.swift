import AppKit
import CleanerKit
import SwiftUI

struct CategoryView: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory

    enum SortOrder: String, CaseIterable, Identifiable {
        case size = "Size"
        case name = "Name"
        case date = "Oldest first"
        var id: String { rawValue }
    }

    @State private var searchText = ""
    @State private var sortOrder: SortOrder = .size
    @State private var showsAllGroups = false

    /// Leftover groups shown before the "more apps" row.
    private let collapsedGroupLimit = 8

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: category.title, subtitle: subtitle) {
                if model.report != nil {
                    SearchPill(prompt: "Filter \(category.shortTitle.lowercased())", text: $searchText)
                    SortMenu(selection: $sortOrder)
                } else {
                    ScanPill()
                }
            }
            .padding(.horizontal, 28)

            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if model.report != nil {
                            LegendCard()
                        }
                        content
                        footer
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, model.report == nil ? 28 : 104)
                }

                if model.report != nil {
                    CleanBar(category: category)
                        .padding(.horizontal, 28)
                        .padding(.bottom, 22)
                }
            }
        }
    }

    // MARK: Header

    private var subtitle: String {
        guard model.report != nil else { return category.summary }
        let items = model.visibleItems(in: category)
        let size = Format.bytes(model.totalSize(in: category))
        if items.isEmpty { return "Nothing to clean here" }
        if category == .appLeftovers {
            let apps = Set(items.map(groupKey)).count
            return "\(Format.count(items.count, "item")) from \(Format.count(apps, "app")) you removed · \(size)"
        }
        return "\(Format.count(items.count, "item")) · \(size)"
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if model.report == nil {
            EmptyStateCard(
                glyph: category.glyph,
                color: category.tileColor,
                title: "Not scanned yet",
                message: "Scan your Mac to see what can be cleaned here."
            ) {
                ScanPill()
            }
        } else if filteredItems.isEmpty {
            EmptyStateCard(
                glyph: searchText.isEmpty ? "check" : "search",
                color: searchText.isEmpty ? Theme.mint : Theme.fog,
                title: searchText.isEmpty ? "Nothing to clean here" : "No matches",
                message: searchText.isEmpty
                    ? "Nothing in this section needs attention right now."
                    : "Nothing here matches “\(searchText)”."
            ) {
                EmptyView()
            }
        } else if category == .appLeftovers {
            let groups = groupedLeftovers
            let shown = showsAllGroups || !searchText.isEmpty ? groups : Array(groups.prefix(collapsedGroupLimit))
            LazyVStack(spacing: 14) {
                ForEach(shown, id: \.key) { group in
                    LeftoverGroupCard(group: group)
                }
            }
            if shown.count < groups.count {
                let rest = groups.dropFirst(shown.count)
                let restSize = rest.reduce(Int64(0)) { $0 + $1.size }
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showsAllGroups = true }
                } label: {
                    HStack(spacing: 8) {
                        Glyph(name: "chevdown", size: 14, tint: .muted)
                        Text(verbatim: "\(Format.count(rest.count, "more app", plural: "more apps")) · \(Format.bytes(restSize))")
                            .font(Theme.font(13, .medium))
                            .foregroundStyle(Theme.inkSecondary)
                    }
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { HairlineDivider() }
                    ItemRow(item: item, showsOwner: true)
                }
            }
            .padding(.vertical, 4)
            .card(radius: 18)
        }
    }

    @ViewBuilder
    private var footer: some View {
        let hidden = model.hiddenLowConfidenceCount(in: category)
        if model.report != nil, hidden > 0 {
            HStack(spacing: 6) {
                Spacer()
                Glyph(name: "warn", size: 14, tint: .muted)
                Text(verbatim: "\(Format.count(hidden, "item")) that \(hidden == 1 ? "needs" : "need") a closer look \(hidden == 1 ? "is" : "are") hidden.")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.inkSecondary)
                Button("Show them") { model.showLowConfidence = true }
                    .buttonStyle(.plain)
                    .font(Theme.font(13, .bold))
                    .underline()
            }
            .padding(.horizontal, 6)
        }
    }

    // MARK: Filtering and grouping

    private var filteredItems: [CleanableItem] {
        let items = model.visibleItems(in: category).filter { item in
            searchText.isEmpty
                || item.ownerName.localizedCaseInsensitiveContains(searchText)
                || item.url.path.localizedCaseInsensitiveContains(searchText)
        }
        switch sortOrder {
        case .size:
            return items.sorted { $0.sizeInBytes > $1.sizeInBytes }
        case .name:
            return items.sorted { $0.ownerName.localizedCaseInsensitiveCompare($1.ownerName) == .orderedAscending }
        case .date:
            return items.sorted { ($0.lastModified ?? .distantPast) < ($1.lastModified ?? .distantPast) }
        }
    }

    /// Leftovers grouped by the app they belonged to.
    private var groupedLeftovers: [LeftoverGroup] {
        let grouped = Dictionary(grouping: filteredItems, by: groupKey)
        let groups = grouped.map { key, items in
            LeftoverGroup(
                key: key,
                title: items.first?.ownerName ?? key,
                identifier: items.compactMap(\.ownerIdentifier).first,
                items: items
            )
        }
        switch sortOrder {
        case .size:
            return groups.sorted { $0.size > $1.size }
        case .name:
            return groups.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .date:
            return groups.sorted {
                ($0.items.compactMap(\.lastModified).max() ?? .distantPast) < ($1.items.compactMap(\.lastModified).max() ?? .distantPast)
            }
        }
    }

    /// "com.foo.app.helper" and "com.foo.app" belong to the same app: group by the first three parts.
    private func groupKey(_ item: CleanableItem) -> String {
        guard let identifier = item.ownerIdentifier else { return item.ownerName.lowercased() }
        return identifier.lowercased().split(separator: ".").prefix(3).joined(separator: ".")
    }
}

struct LeftoverGroup {
    let key: String
    let title: String
    let identifier: String?
    let items: [CleanableItem]
    var size: Int64 { items.reduce(0) { $0 + $1.sizeInBytes } }
}

// MARK: - Group card

private struct LeftoverGroupCard: View {
    @Environment(AppModel.self) private var model
    let group: LeftoverGroup

    var body: some View {
        let selectedCount = group.items.filter { model.isSelected($0) }.count
        let mark: CheckboxBox.Mark = selectedCount == 0 ? .off : (selectedCount == group.items.count ? .on : .mixed)

        VStack(spacing: 0) {
            Button {
                model.setSelected(mark != .on, for: group.items)
            } label: {
                HStack(spacing: 14) {
                    CheckboxBox(mark: mark)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.title)
                            .font(Theme.font(15, .bold))
                            .lineLimit(1)
                        Text([group.identifier, Format.count(group.items.count, "item")].compactMap { $0 }.joined(separator: " · "))
                            .font(Theme.font(12))
                            .foregroundStyle(Theme.inkSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    Text(Format.bytes(group.size))
                        .font(Theme.font(15, .heavy))
                        .monospacedDigit()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.title), \(Format.bytes(group.size))")
            .accessibilityValue(mark == .on ? "Selected" : (mark == .mixed ? "Partly selected" : "Not selected"))

            ForEach(group.items) { item in
                HairlineDivider()
                ItemRow(item: item, showsOwner: false, indent: 30)
            }
        }
        .card(radius: 18)
    }
}

// MARK: - Item row

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanableItem
    var showsOwner = false
    var indent: CGFloat = 0

    @State private var isHovered = false

    var body: some View {
        let isSelected = model.isSelected(item)

        HStack(spacing: 12) {
            CheckboxBox(mark: isSelected ? .on : .off)
            VStack(alignment: .leading, spacing: 1) {
                (Text(showsOwner ? item.ownerName : item.locationLabel).foregroundStyle(Theme.inkSecondary)
                    + Text(" · ").foregroundStyle(Theme.inkSecondary)
                    + Text(showsOwner ? item.locationLabel.lowercased() : item.name).font(Theme.font(13, .bold)))
                    .font(Theme.font(13))
                    .lineLimit(1)
                Text(model.displayPath(item))
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            ConfidenceBadge(confidence: item.confidence)
            Text(Format.relative(item.lastModified))
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
                .frame(width: 110, alignment: .trailing)
            Text(Format.bytes(item.sizeInBytes))
                .font(Theme.font(13.5, .bold))
                .monospacedDigit()
                .frame(width: 76, alignment: .trailing)
        }
        .padding(.leading, 18 + indent)
        .padding(.trailing, 18)
        .padding(.vertical, 9)
        .background(isHovered ? Theme.window : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { model.setSelected(!isSelected, for: [item]) }
        .onHover { isHovered = $0 }
        .help(item.reason)
        .contextMenu {
            Button("Reveal in Finder") { model.reveal(item.url) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.path, forType: .string)
            }
            Divider()
            Text(item.reason)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityAction { model.setSelected(!isSelected, for: [item]) }
    }
}

// MARK: - Supporting views

private struct LegendCard: View {
    var body: some View {
        HStack(spacing: 18) {
            legend(.high, "ticked for you")
            legend(.medium, "review first")
            legend(.low, "may still be needed")
            Spacer(minLength: 12)
            Text("Hover over an item to see why it was flagged")
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .card(radius: 14)
    }

    private func legend(_ confidence: Confidence, _ text: String) -> some View {
        HStack(spacing: 7) {
            ConfidenceBadge(confidence: confidence)
            Text(text)
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
    }
}

private struct SortMenu: View {
    @Binding var selection: CategoryView.SortOrder

    var body: some View {
        Menu {
            Picker("Sort by", selection: $selection) {
                ForEach(CategoryView.SortOrder.allCases) { order in
                    Text(order.rawValue).tag(order)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Text("Sort: \(selection.rawValue)")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .font(Theme.font(13, .semibold))
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Color.white, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.controlBorder))
    }
}

struct EmptyStateCard<Actions: View>: View {
    let glyph: String
    let color: Color
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 12) {
            IconTile(glyph: glyph, color: color, size: 64)
            Text(title)
                .font(Theme.font(20, .heavy))
            Text(message)
                .font(Theme.font(13.5))
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .fixedSize(horizontal: false, vertical: true)
            actions
                .padding(.top, 6)
        }
        .padding(.vertical, 48)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
        .card()
    }
}

/// The floating bar at the bottom of a category: what's selected and the Move to Trash button.
struct CleanBar: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory
    @State private var isConfirming = false

    var body: some View {
        let selected = model.selectedItems(in: category)
        let size = model.selectedSize(in: category)

        HStack(spacing: 12) {
            Text("\(selected.count.formatted()) selected")
                .font(Theme.font(13.5, .bold))
            Text(verbatim: selected.isEmpty ? "Tick the items you want to remove" : "\(Format.bytes(size)) will be moved to the Trash")
                .font(Theme.font(13))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 12)
            if model.phase == .cleaning {
                MistSpinner(size: 16, lineWidth: 2)
            }
            Button("Select recommended") { model.selectRecommended(in: category) }
                .buttonStyle(PillButtonStyle())
            Button {
                isConfirming = true
            } label: {
                PillLabel(title: "Move to Trash…", glyph: "trash", tint: .white)
            }
            .buttonStyle(PillButtonStyle(kind: .primary))
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(selected.isEmpty || model.phase != .idle)
        }
        .padding(.leading, 22)
        .padding(.trailing, 10)
        .frame(height: 56)
        .background(Color.white, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.border))
        .shadow(color: Theme.ink.opacity(0.08), radius: 16, y: 6)
        .confirmationDialog("Move \(Format.count(selected.count, "item")) to the Trash?", isPresented: $isConfirming) {
            Button("Move to Trash", role: .destructive) {
                Task { await model.cleanSelection(in: category) }
            }
        } message: {
            Text("This frees about \(Format.bytes(size)) once you empty the Trash. Until then you can put everything back from History.")
        }
    }
}
