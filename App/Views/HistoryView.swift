import AppKit
import CleanerKit
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingClear = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "History", subtitle: "Everything Mac Cleaner moved to the Trash") {
                Button {
                    model.openTrash()
                } label: {
                    PillLabel(title: "Open Trash", glyph: "trash")
                }
                .buttonStyle(PillButtonStyle())

                Button("Clear History") { isConfirmingClear = true }
                    .buttonStyle(PillButtonStyle())
                    .disabled(model.history.isEmpty)
            }
            .padding(.horizontal, 28)

            ScrollView {
                if model.history.isEmpty {
                    EmptyStateCard(
                        glyph: "history",
                        color: Theme.sky,
                        title: "No cleanups yet",
                        message: "Everything you move to the Trash appears here, so you can put it back until you empty the Trash."
                    ) {
                        EmptyView()
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 28)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.history.enumerated()), id: \.element.id) { index, record in
                            TimelineEntry(record: record, isLast: index == model.history.count - 1)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 28)
                }
            }
        }
        .confirmationDialog("Clear the cleanup history?", isPresented: $isConfirmingClear) {
            Button("Clear History", role: .destructive) {
                Task { await model.clearHistory() }
            }
        } message: {
            Text("Items stay in the Trash, but Mac Cleaner will no longer be able to put them back for you.")
        }
        .task { await model.reloadHistory() }
    }
}

// MARK: - Timeline

private struct TimelineEntry: View {
    let record: CleanupRecord
    let isLast: Bool

    var body: some View {
        RecordCard(record: record)
            .padding(.leading, 30)
            .padding(.bottom, 14)
            .background(alignment: .topLeading) {
                ZStack(alignment: .top) {
                    if !isLast {
                        Rectangle()
                            .fill(Theme.border)
                            .frame(width: 2)
                            .padding(.top, 42)
                    }
                    Circle()
                        .fill(dotColor)
                        .frame(width: 12, height: 12)
                        .padding(.top, 26)
                }
                .frame(width: 12)
                .frame(maxHeight: .infinity, alignment: .top)
            }
    }

    private var dotColor: Color {
        if record.restorableCount == 0 { return Theme.diskUsed }
        return record.uninstalledAppName != nil ? CleanupCategory.caches.chartColor : Theme.reclaim
    }
}

private struct RecordCard: View {
    @Environment(AppModel.self) private var model
    let record: CleanupRecord
    @State private var isExpanded = false

    private let collapsedLimit = 4

    var body: some View {
        let restorable = record.restorableCount
        let restoredCount = record.items.filter(\.restored).count
        let isFaded = restorable == 0

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Format.timelineStamp(record.date))
                        .font(Theme.font(12, .semibold))
                        .foregroundStyle(Theme.inkSecondary)
                    Text(record.uninstalledAppName.map { "Uninstalled \($0)" } ?? "Cleanup")
                        .font(Theme.font(16, .heavy))
                        .lineLimit(1)
                    Text(summary(restoredCount: restoredCount))
                        .font(Theme.font(12.5))
                        .foregroundStyle(Theme.inkSecondary)
                }
                Spacer(minLength: 12)
                if restorable > 0 {
                    Button {
                        Task { await model.restore(record) }
                    } label: {
                        PillLabel(title: "Put Back \(Format.count(restorable, "Item"))", glyph: "undo")
                    }
                    .buttonStyle(PillButtonStyle())
                    .disabled(model.phase != .idle)
                } else {
                    Text(restoredCount == record.items.count
                         ? "Everything was put back"
                         : "Trash was emptied, so these can't be put back")
                        .font(Theme.font(12))
                        .foregroundStyle(Theme.inkSecondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)

            if !isFaded {
                let shown = isExpanded ? record.items : Array(record.items.prefix(collapsedLimit))
                ForEach(shown) { item in
                    HairlineDivider()
                    HistoryItemRow(item: item)
                }
                if record.items.count > collapsedLimit {
                    HairlineDivider()
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { isExpanded.toggle() }
                    } label: {
                        Text(verbatim: isExpanded ? "Show fewer" : "+ \(Format.count(record.items.count - collapsedLimit, "more item"))")
                            .font(Theme.font(12.5, .medium))
                            .foregroundStyle(Theme.inkSecondary)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .card(radius: 18, fill: isFaded ? Theme.window : Theme.card)
        .opacity(isFaded ? 0.8 : 1)
    }

    private func summary(restoredCount: Int) -> String {
        var parts = [Format.count(record.items.count, "item"), Format.bytes(record.totalBytes)]
        if restoredCount > 0, restoredCount < record.items.count {
            parts.append("\(restoredCount.formatted()) already put back")
        }
        return parts.joined(separator: " · ")
    }
}

private struct HistoryItemRow: View {
    @Environment(AppModel.self) private var model
    let item: TrashedItem

    var body: some View {
        HStack(spacing: 12) {
            if item.originalURL.pathExtension == "app" {
                IconTile(glyph: "uninstaller", color: Theme.lilac, size: 26)
            } else {
                IconTile(glyph: item.category.glyph, color: item.category.tileColor, size: 26)
            }
            Text(item.ownerName)
                .font(Theme.font(13, .bold))
                .lineLimit(1)
            Text(model.displayPath(item.originalURL))
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 12)
            if item.restored {
                Text("Put back")
                    .font(Theme.font(11, .bold))
                    .foregroundStyle(Theme.green)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Theme.mint, in: Capsule())
            } else if !item.canRestore {
                Text("Not in Trash")
                    .font(Theme.font(11, .bold))
                    .foregroundStyle(Theme.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Theme.fog, in: Capsule())
            }
            Text(Format.bytes(item.sizeInBytes))
                .font(Theme.font(13, .bold))
                .monospacedDigit()
                .frame(width: 76, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .contextMenu {
            if let trashed = item.trashedURL, item.canRestore {
                Button("Show in Trash") { model.reveal(trashed) }
            }
        }
    }
}

extension CleanupRecord {
    /// The app's name when this record is an uninstall (it holds an .app bundle).
    var uninstalledAppName: String? {
        guard let app = items.first(where: { $0.originalURL.pathExtension == "app" }) else { return nil }
        return app.originalURL.deletingPathExtension().lastPathComponent
    }
}
