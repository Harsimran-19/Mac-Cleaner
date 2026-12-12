import CleanerKit
import SwiftUI

/// Shown in place of a Pro page until Pro is unlocked.
struct UpgradeView: View {
    @Environment(AppModel.self) private var model
    let title: String
    let glyph: String
    let pitch: String

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: title, subtitle: "Part of Mac Cleaner Pro") {
                StatusChip(text: "Pro", glyph: "star", tint: .ink, foreground: Theme.violet, background: Theme.violetBackground)
            }
            .padding(.horizontal, 28)

            ScrollView {
                VStack(spacing: 18) {
                    HStack(spacing: 14) {
                        IconTile(glyph: glyph, color: Theme.lilac, size: 46)
                        Text(pitch)
                            .font(Theme.font(14))
                            .foregroundStyle(Theme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(18)
                    .card(radius: 16)

                    UpgradeCard()
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
        }
    }
}

/// Free versus Pro, the price, and the ways to unlock.
struct UpgradeCard: View {
    @Environment(AppModel.self) private var model
    @State private var showsKeyField = false
    @State private var key = ""

    static let freeFeatures = [
        "Scan your whole Mac",
        "Clean app leftovers, caches, logs and installers",
        "Developer files, Mail attachments and device backups",
        "Uninstaller that finds every related file",
        "History with Put Back",
        "Menu bar meter and low storage alerts"
    ]
    static let proFeatures = [
        "Large & Old Files",
        "Duplicates and similar photos",
        "Disk Map of your whole Mac",
        "Leftovers watcher",
        "Scheduled cleans",
        "Every future update, no subscription"
    ]

    var body: some View {
        let pro = model.pro
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Unlock Mac Cleaner Pro").font(Theme.font(22, .heavy))
                Text("Pay once and keep it. No subscription.").font(Theme.font(13.5)).foregroundStyle(Theme.inkSecondary)
            }

            HStack(alignment: .top, spacing: 14) {
                FeatureColumn(title: "Free", subtitle: "what you have now", features: Self.freeFeatures, fill: Theme.window, check: .muted)
                FeatureColumn(title: "Pro", subtitle: "everything in Free, plus", features: Self.proFeatures, fill: Theme.violetBackground.opacity(0.55), check: .ink)
            }

            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pro.price).font(Theme.font(28, .heavy))
                    Text("once, for up to 3 of your Macs").font(Theme.font(12.5)).foregroundStyle(Theme.inkSecondary)
                }
                Spacer()
                Button("I Have a License Key") { showsKeyField.toggle() }
                    .buttonStyle(PillButtonStyle())
                Button {
                    pro.openCheckout()
                } label: {
                    Text("Buy Pro for \(pro.price)")
                }
                .buttonStyle(PillButtonStyle(kind: .primary, large: true))
                .disabled(pro.checkoutURL == nil)
            }

            if showsKeyField {
                HStack(spacing: 10) {
                    TextField("Paste your license key", text: $key)
                        .textFieldStyle(.plain)
                        .font(Theme.font(13))
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.controlBorder))
                        .onSubmit { Task { await pro.activate(key: key) } }
                    if pro.isWorking {
                        MistSpinner(size: 18, lineWidth: 2)
                    }
                    Button("Activate") { Task { await pro.activate(key: key) } }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || pro.isWorking)
                }
            }
            if let error = pro.errorMessage {
                Text(error).font(Theme.font(12.5)).foregroundStyle(Theme.rose)
            }

            Text(pro.checkoutURL == nil
                 ? "Checkout isn't set up in this build yet."
                 : "Checkout opens in your browser. Your license key arrives by email and unlocks Pro right away.")
                .font(Theme.font(12))
                .foregroundStyle(Theme.inkSecondary)
        }
        .padding(22)
        .card(radius: 20)
    }
}

private struct FeatureColumn: View {
    let title: String
    let subtitle: String
    let features: [String]
    let fill: Color
    let check: GlyphTint

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(Theme.font(15, .heavy))
                Text(subtitle).font(Theme.font(12)).foregroundStyle(Theme.inkSecondary)
            }
            ForEach(features, id: \.self) { feature in
                HStack(alignment: .top, spacing: 8) {
                    Glyph(name: "check", size: 14, tint: check)
                    Text(feature).font(Theme.font(13)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
