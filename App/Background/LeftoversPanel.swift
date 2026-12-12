import AppKit
import CleanerKit
import SwiftUI

/// The small floating panel that appears after an app is deleted, offering to remove what it left behind.
/// It never removes anything on its own.
@MainActor
final class LeftoversPanelController {
    private var panel: NSPanel?

    func show(app: InstalledApp, wentToTrash: Bool, leftovers: [CleanableItem], model: AppModel) {
        close()
        let view = LeftoversPanelView(
            appName: app.name,
            wentToTrash: wentToTrash,
            leftovers: leftovers,
            remove: { [weak self] in
                self?.close()
                Task {
                    guard let outcome = await model.clean(leftovers, showResult: false), outcome.movedCount > 0 else { return }
                    Notifier.post(
                        id: "leftovers-\(app.bundleIdentifier)",
                        title: "Removed \(Format.bytes(outcome.freedBytes)) left by \(app.name)",
                        body: "It's in the Trash. You can put it back from History in Mac Cleaner."
                    )
                }
            },
            review: { [weak self] in
                self?.close()
                model.showPage(.category(.appLeftovers), rescan: true)
            },
            dismiss: { [weak self] in self?.close() }
        )
        .environment(model)

        let hosting = NSHostingView(rootView: view)
        hosting.frame.size = hosting.fittingSize
        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hosting
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - panel.frame.width - 16, y: screen.maxY - panel.frame.height - 12))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// A borderless panel that can still take clicks and key presses.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private struct LeftoversPanelView: View {
    let appName: String
    let wentToTrash: Bool
    let leftovers: [CleanableItem]
    let remove: () -> Void
    let review: () -> Void
    let dismiss: () -> Void

    var body: some View {
        let total = leftovers.reduce(0) { $0 + $1.sizeInBytes }
        let groups = Dictionary(grouping: leftovers, by: \.locationLabel)
            .map { (label: $0.key, bytes: $0.value.reduce(0) { $0 + $1.sizeInBytes }) }
            .sorted { $0.bytes > $1.bytes }

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(glyph: "trash", color: Theme.lilac, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(wentToTrash ? "\(appName) went to the Trash" : "\(appName) was removed")
                        .font(Theme.font(14.5, .heavy))
                    Text("It left \(Format.bytes(total)) behind in \(Format.count(groups.count, "place")).")
                        .font(Theme.font(12.5))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: dismiss) {
                    Glyph(name: "x", size: 14, tint: .muted)
                }
                .buttonStyle(.plain)
                .help("Not now")
            }

            VStack(spacing: 0) {
                ForEach(groups.prefix(5), id: \.label) { group in
                    HStack {
                        Text(group.label).font(Theme.font(12.5, .medium)).lineLimit(1)
                        Spacer()
                        Text(Format.bytes(group.bytes)).font(Theme.font(12.5, .bold)).monospacedDigit()
                    }
                    .padding(.vertical, 7)
                    if group.label != groups.prefix(5).last?.label { HairlineDivider() }
                }
            }
            .padding(.horizontal, 12)
            .background(Theme.window, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 8) {
                Button(action: remove) {
                    Text("Remove Leftovers").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(kind: .primary))
                Button("Review…", action: review)
                    .buttonStyle(PillButtonStyle())
            }
            Text("Everything goes to the Trash, so you can put it back.")
                .font(Theme.font(11.5))
                .foregroundStyle(Theme.inkSecondary)
        }
        .padding(16)
        .frame(width: 340)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.border))
        .foregroundStyle(Theme.ink)
        .preferredColorScheme(.light)
    }
}
