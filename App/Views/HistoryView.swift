import AppKit
import CleanerKit
import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingClear = false

    var body: some View {
        Group {
            if model.history.isEmpty {
                ContentUnavailableView {
                    Label("No cleanups yet", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text("Everything you move to the Trash appears here, so you can put it back until you empty the Trash.")
                }
            } else {
                List {
                    ForEach(model.history) { record in
                        HistoryRow(record: record)
                    }
                }
            }
        }
        .navigationTitle("History")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                } label: {
                    Label("Open Trash", systemImage: "trash")
                }
                Button("Clear History") { isConfirmingClear = true }
                    .disabled(model.history.isEmpty)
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

private struct HistoryRow: View {
    @Environment(AppModel.self) private var model
    let record: CleanupRecord
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            ForEach(record.items) { item in
                HStack {
                    Text(item.ownerName)
                    Text(item.originalURL.lastPathComponent)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if item.restored {
                        Text("Put back").font(.caption).foregroundStyle(.green)
                    } else if !item.canRestore {
                        Text("Not in Trash").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(Format.bytes(item.sizeInBytes))
                        .monospacedDigit()
                        .frame(width: 80, alignment: .trailing)
                }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.date.formatted(date: .abbreviated, time: .shortened))
                        .fontWeight(.medium)
                    Text("\(record.items.count) items · \(Format.bytes(record.totalBytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if record.restorableCount > 0 {
                    Button("Put Back \(record.restorableCount) Items") {
                        Task { await model.restore(record) }
                    }
                }
            }
        }
    }
}
