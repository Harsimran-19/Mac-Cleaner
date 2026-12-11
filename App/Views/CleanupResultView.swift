import AppKit
import CleanerKit
import SwiftUI

/// Shown after items move to the Trash: what moved, what was skipped and why.
struct CleanupResultView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let outcome: CleanupOutcome
    let onShowHistory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                if outcome.movedCount > 0 {
                    IconTile(glyph: "check", color: Theme.mint, size: 64, tint: .green, glyphScale: 0.5)
                } else {
                    IconTile(glyph: "warn", color: Theme.roseBackground, size: 64, tint: .rose, glyphScale: 0.5)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(Theme.font(22, .heavy))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .font(Theme.font(13.5))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                StatTile(value: Format.bytes(outcome.freedBytes), label: "ready to free", color: Theme.softBlue)
                StatTile(value: outcome.movedCount.formatted(), label: outcome.movedCount == 1 ? "item moved" : "items moved", color: Color(hex: 0xE9FBF1))
                if !outcome.failures.isEmpty {
                    StatTile(value: outcome.failures.count.formatted(), label: outcome.failures.count == 1 ? "item skipped" : "items skipped", color: Theme.roseBackground)
                }
            }
            .padding(.top, 22)

            if !outcome.failures.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Skipped items")
                        .font(Theme.font(13.5, .bold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(outcome.failures) { failure in
                                HairlineDivider()
                                HStack(alignment: .top, spacing: 12) {
                                    IconTile(glyph: "warn", color: Theme.roseBackground, size: 30, tint: .rose)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(failure.url.lastPathComponent)
                                            .font(Theme.font(13.5, .bold))
                                            .lineLimit(1)
                                        Text(model.displayPath(failure.url))
                                            .font(Theme.font(12))
                                            .foregroundStyle(Theme.inkSecondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Text(failure.message)
                                            .font(Theme.font(12.5))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(14)
                            }
                        }
                    }
                    .frame(maxHeight: 240)
                }
                .card(radius: 16)
                .padding(.top, 18)
            }

            HStack {
                Button {
                    onShowHistory()
                } label: {
                    PillLabel(title: "Show History", glyph: "history")
                }
                .buttonStyle(PillButtonStyle())
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 22)
        }
        .padding(28)
        .frame(width: 600)
        .background(Color.white)
        .foregroundStyle(Theme.ink)
    }

    private var title: String {
        if outcome.movedCount == 0 { return "Nothing was moved" }
        return "\(Format.count(outcome.movedCount, "item")) moved to the Trash"
    }

    private var message: String {
        if outcome.movedCount == 0 {
            return "macOS didn't allow Mac Cleaner to move these items. The reasons are below."
        }
        return "The space is freed when you empty the Trash. Until then, you can put everything back from History."
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(Theme.font(22, .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.inkSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
