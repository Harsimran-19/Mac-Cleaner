import AppKit
import CleanerKit
import SwiftUI

struct CategoryView: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory

    enum SortOrder: String, CaseIterable, Identifiable {
        case size = "Size"
        case name = "Name"
        case date = "Last Modified"
        var id: String { rawValue }
    }

    @State private var searchText = ""
    @State private var sortOrder: SortOrder = .size

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            if model.report != nil {
                CleanBar(category: category)
            }
        }
        .navigationTitle(category.title)
        .searchable(text: $searchText, placement: .toolbar, prompt: "Filter")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ScanButton()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(category.summary)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ConfidenceLegend()
            }
            Spacer(minLength: 20)
            if model.report != nil {
                Picker("Sort by", selection: $sortOrder) {
                    ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                }
                .frame(width: 180)
                Menu("Select") {
                    Button("Recommended") { model.selectRecommended(in: category) }
                    Button("All") { model.setSelected(true, for: filteredItems) }
                    Button("None") { model.setSelected(false, for: filteredItems) }
                }
                .fixedSize()
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private var content: some View {
        if model.report == nil {
            ContentUnavailableView {
                Label("Not scanned yet", systemImage: category.symbolName)
            } description: {
                Text("Scan your Mac to see what can be cleaned here.")
            } actions: {
                ScanButton(prominent: true)
            }
        } else if filteredItems.isEmpty {
            ContentUnavailableView {
                Label(searchText.isEmpty ? "Nothing to clean" : "No matches", systemImage: "checkmark.seal")
            } description: {
                if searchText.isEmpty {
                    Text(model.showLowConfidence
                         ? "Nothing in this section can be removed right now."
                         : "Nothing here needs attention. Items that need a closer look are hidden; turn them on in Settings.")
                }
            }
        } else if category == .appLeftovers {
            List {
                ForEach(groupedLeftovers, id: \.key) { group in
                    Section {
                        ForEach(group.items) { item in
                            ItemRow(item: item, showOwner: false)
                        }
                    } header: {
                        GroupHeader(title: group.title, items: group.items)
                    }
                }
            }
        } else {
            List(filteredItems) { item in
                ItemRow(item: item, showOwner: true)
            }
        }
    }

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

    private struct LeftoverGroup {
        let key: String
        let title: String
        let items: [CleanableItem]
        var size: Int64 { items.reduce(0) { $0 + $1.sizeInBytes } }
    }

    /// Leftovers grouped by the app they belonged to.
    private var groupedLeftovers: [LeftoverGroup] {
        let items = filteredItems
        let grouped = Dictionary(grouping: items) { item in
            item.ownerIdentifier.map { Self.groupKey(for: $0) } ?? item.ownerName.lowercased()
        }
        let groups = grouped.map { key, items in
            LeftoverGroup(key: key, title: items.first?.ownerName ?? key, items: items)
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
    private static func groupKey(for identifier: String) -> String {
        identifier.lowercased().split(separator: ".").prefix(3).joined(separator: ".")
    }
}

private struct GroupHeader: View {
    @Environment(AppModel.self) private var model
    let title: String
    let items: [CleanableItem]

    var body: some View {
        let selectedCount = items.filter(model.isSelected).count
        HStack {
            Toggle(isOn: Binding(
                get: { selectedCount == items.count },
                set: { model.setSelected($0, for: items) }
            )) {
                Text(title).font(.headline)
            }
            .toggleStyle(.checkbox)
            Text("\(items.count) items")
                .foregroundStyle(.secondary)
            Spacer()
            Text(Format.bytes(items.reduce(0) { $0 + $1.sizeInBytes }))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanableItem
    let showOwner: Bool

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: model.binding(for: item))
                .labelsHidden()
                .toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 2) {
                Text(showOwner ? item.ownerName : "\(item.locationLabel): \(item.name)")
                    .lineLimit(1)
                Text(model.displayPath(item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            ConfidenceBadge(confidence: item.confidence)
            Text(Format.relative(item.lastModified))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .trailing)
            Text(Format.bytes(item.sizeInBytes))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.vertical, 2)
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
    }
}

struct ConfidenceBadge: View {
    let confidence: Confidence

    var body: some View {
        Text(confidence.label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }

    private var color: Color {
        switch confidence {
        case .high: return .green
        case .medium: return .orange
        case .low: return .red
        }
    }
}

struct ConfidenceLegend: View {
    var body: some View {
        HStack(spacing: 12) {
            ForEach(Confidence.allCases.reversed(), id: \.self) { confidence in
                HStack(spacing: 4) {
                    ConfidenceBadge(confidence: confidence)
                    Text(description(confidence))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func description(_ confidence: Confidence) -> String {
        switch confidence {
        case .high: return "selected for you"
        case .medium: return "review first"
        case .low: return "may still be needed"
        }
    }
}

struct CleanBar: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory
    @State private var isConfirming = false

    var body: some View {
        let selected = model.selectedItems(in: category)
        let size = model.selectedSize(in: category)
        HStack {
            Text("\(selected.count) selected · \(Format.bytes(size))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer()
            if model.phase == .cleaning {
                ProgressView().controlSize(.small)
            }
            Button {
                isConfirming = true
            } label: {
                Label("Move to Trash", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(selected.isEmpty || model.phase != .idle)
        }
        .padding(12)
        .background(.bar)
        .confirmationDialog("Move \(selected.count) items to the Trash?", isPresented: $isConfirming) {
            Button("Move to Trash", role: .destructive) {
                Task { await model.cleanSelection(in: category) }
            }
        } message: {
            Text("This frees about \(Format.bytes(size)) once you empty the Trash. You can put items back from History until then.")
        }
    }
}
