import AppKit
import CleanerKit
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Binding var sidebarSelection: SidebarItem?
    @State private var isConfirming = false

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                DiskUsageHeader(status: model.diskStatus)

                if model.report == nil {
                    welcome
                } else {
                    summary
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(CleanupCategory.allCases) { category in
                            CategoryCard(category: category) {
                                sidebarSelection = .category(category)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Overview")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ScanButton()
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text("Find space you can safely free up")
                .font(.title2.bold())
            Text("Mac Cleaner looks for data left behind by apps you removed, caches, logs, developer files and old installers. Nothing is removed until you review it, and everything goes to the Trash first.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 520)
            ScanButton(prominent: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var summary: some View {
        let selectedSize = model.selectedSize()
        let selectedCount = model.selectedItems().count
        return HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ready to free")
                    .foregroundStyle(.secondary)
                Text(Format.bytes(selectedSize))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("\(selectedCount) items selected. Only items marked Safe are selected for you; review the rest in each section.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                isConfirming = true
            } label: {
                Label("Move to Trash", systemImage: "trash")
                    .padding(.horizontal, 8)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .disabled(selectedCount == 0 || model.phase != .idle)
            .confirmationDialog(
                "Move \(selectedCount) items to the Trash?",
                isPresented: $isConfirming
            ) {
                Button("Move to Trash", role: .destructive) {
                    Task { await model.cleanSelection() }
                }
            } message: {
                Text("This frees about \(Format.bytes(selectedSize)) once you empty the Trash. You can put items back from History until then.")
            }
        }
        .padding(20)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ScanButton: View {
    @Environment(AppModel.self) private var model
    var prominent = false

    var body: some View {
        if prominent {
            button.buttonStyle(.borderedProminent).controlSize(.large)
        } else {
            button
        }
    }

    private var button: some View {
        Button {
            Task { await model.scan() }
        } label: {
            if model.phase == .scanning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Scanning…")
                }
            } else {
                Label(model.report == nil ? "Scan" : "Scan Again", systemImage: "magnifyingglass")
            }
        }
        .disabled(model.phase != .idle)
    }
}

struct DiskUsageHeader: View {
    let status: DiskStatus?

    var body: some View {
        if let status {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Macintosh HD", systemImage: "internaldrive")
                        .font(.headline)
                    Spacer()
                    Text("\(Format.bytes(status.availableBytes)) available of \(Format.bytes(status.totalBytes))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: status.usedFraction)
                    .tint(status.usedFraction > 0.9 ? Color.red : (status.usedFraction > 0.75 ? Color.orange : Color.accentColor))
            }
        }
    }
}

struct CategoryCard: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory
    let action: () -> Void

    var body: some View {
        let items = model.visibleItems(in: category)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: category.symbolName)
                        .font(.title2)
                        .foregroundStyle(.tint)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.tertiary)
                }
                Text(category.title)
                    .font(.headline)
                Text(Format.bytes(model.totalSize(in: category)))
                    .font(.title2.bold())
                    .monospacedDigit()
                Text(items.isEmpty ? "Nothing found" : "\(items.count) items · \(Format.bytes(model.selectedSize(in: category))) selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}
