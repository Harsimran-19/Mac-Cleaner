import AppKit
import CleanerKit
import SwiftUI

/// The menu bar item: free space at a glance.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 4) {
            Image("glyph-drive")
                .renderingMode(.template)
            if let disk = model.diskStatus {
                Text(Format.bytes(disk.availableBytes))
            }
        }
        .onAppear {
            model.openMainWindow = { openWindow(id: "main") }
        }
    }
}

/// The window that drops down from the menu bar item.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var isConfirming = false

    var body: some View {
        let disk = model.diskStatus
        let settings = model.automation
        let safe = model.safeItems
        let safeBytes = safe.reduce(0) { $0 + $1.sizeInBytes }
        let isLow = disk.map { $0.availableBytes < settings.lowStorageThresholdBytes } ?? false

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BrandMark(size: 26)
                Text("Mac Cleaner").font(Theme.font(14, .bold))
                Spacer()
                if model.phase != .idle {
                    MistSpinner(size: 14, lineWidth: 2)
                }
            }

            if let disk {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(model.volumeName).font(Theme.font(13, .semibold))
                        Spacer()
                        if isLow {
                            Text("Almost full")
                                .font(Theme.font(11.5, .bold))
                                .foregroundStyle(Theme.rose)
                                .padding(.horizontal, 8)
                                .frame(height: 20)
                                .background(Theme.roseBackground, in: Capsule())
                        }
                    }
                    let parts = Format.bytesParts(disk.availableBytes)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(parts.number).font(Theme.font(28, .heavy))
                        Text("\(parts.unit) free of \(Format.bytes(disk.totalBytes))")
                            .font(Theme.font(12.5))
                            .foregroundStyle(Theme.inkSecondary)
                    }
                    FlatBar(fraction: disk.usedFraction, color: isLow ? Theme.rose.opacity(0.7) : Theme.diskUsed)
                        .frame(height: 8)
                }
                .padding(14)
                .background(Theme.window, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if model.report == nil {
                Text("Scan to see how much you can safely clean.")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.inkSecondary)
                Button {
                    Task { await model.scan() }
                } label: {
                    Text("Scan Now").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(model.phase != .idle)
            } else {
                (Text("Mac Cleaner found ") + Text(Format.bytes(safeBytes)).bold() + Text(" you can safely clean."))
                    .font(Theme.font(13))
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    isConfirming = true
                } label: {
                    Text("Clean \(Format.bytes(safeBytes)) of Safe Items").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .disabled(safe.isEmpty || model.phase != .idle)
                .confirmationDialog("Move \(Format.count(safe.count, "Safe item")) to the Trash?", isPresented: $isConfirming) {
                    Button("Move to Trash") {
                        Task { await model.clean(safe) }
                    }
                } message: {
                    Text("Only items marked Safe are included. You can put them back from History.")
                }
            }

            Button {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Text("Open Mac Cleaner").frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle())

            VStack(spacing: 0) {
                if model.pro.isUnlocked, let next = settings.nextAutoClean() {
                    InfoRow(label: "Next automatic clean", value: Format.dayAndTime(next))
                    HairlineDivider()
                }
                if let last = settings.autoCleanRuns.first {
                    InfoRow(label: "Last cleaned", value: "\(Format.relative(last.date)) · \(Format.bytes(last.bytes))")
                    HairlineDivider()
                } else if let lastClean = model.history.first {
                    InfoRow(label: "Last cleaned", value: "\(Format.relative(lastClean.date)) · \(Format.bytes(lastClean.totalBytes))")
                    HairlineDivider()
                }
                InfoRow(label: "Alert below", value: settings.lowStorageAlerts ? "\(settings.lowStorageThresholdGB) GB free" : "Off")
            }
        }
        .padding(16)
        .frame(width: 320)
        .background(Color.white)
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
        .preferredColorScheme(.light)
        .onAppear {
            model.openMainWindow = { openWindow(id: "main") }
            model.diskStatus = DiskStatus.current()
        }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).font(Theme.font(12.5)).foregroundStyle(Theme.inkSecondary)
            Spacer()
            Text(value).font(Theme.font(12.5, .semibold))
        }
        .padding(.vertical, 7)
    }
}
