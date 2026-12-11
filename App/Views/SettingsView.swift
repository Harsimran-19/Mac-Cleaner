import AppKit
import CleanerKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(title: "Scanning", glyph: "search", color: Theme.sky) {
                Toggle(isOn: $model.showLowConfidence) {
                    Text("Show items that need a closer look")
                        .font(Theme.font(13.5, .semibold))
                }
                .toggleStyle(MistCheckboxStyle())
                Text("These are folders Mac Cleaner can't link to a removed app with certainty, such as data from command-line tools. They are never selected for you.")
                    .font(Theme.font(12.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 28)

                HairlineDivider()
                    .padding(.vertical, 4)

                HStack {
                    Text("Treat items changed in the last \(Format.count(model.recentActivityDays, "day")) as in use")
                        .font(Theme.font(13.5, .semibold))
                    Spacer()
                    Stepper("Days", value: $model.recentActivityDays, in: 0...30)
                        .labelsHidden()
                }
                Text("Recently used items are never marked Safe, so they aren't selected automatically.")
                    .font(Theme.font(12.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard(title: "Full Disk Access", glyph: "shield", color: Theme.mint) {
                if model.hasFullDiskAccess {
                    StatusChip(text: "Full Disk Access is on", glyph: "shield", tint: .green, foreground: Theme.green, background: Theme.mint)
                } else {
                    StatusChip(text: "Full Disk Access is off", glyph: "warn", tint: .rose, foreground: Theme.rose, background: Theme.roseBackground)
                }
                Text("Without it, Mac Cleaner can't see the data of sandboxed apps, so it may miss leftovers. Turn it on in System Settings › Privacy & Security › Full Disk Access.")
                    .font(Theme.font(12.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Open System Settings") { model.openFullDiskAccessSettings() }
                        .buttonStyle(PillButtonStyle())
                    Button("Check Again") { model.refreshPermissions() }
                        .buttonStyle(PillButtonStyle())
                }
            }

            SettingsCard(title: "Privacy", glyph: "sparkle", color: Theme.lilac) {
                Text("Mac Cleaner works entirely on your Mac. It doesn't collect analytics or send your file list anywhere. The only network request is the optional update check.")
                    .font(Theme.font(12.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22)
        .frame(width: 540)
        .background(Theme.window)
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    let glyph: String
    let color: Color
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconTile(glyph: glyph, color: color, size: 28)
                Text(title)
                    .font(Theme.font(15, .bold))
            }
            .padding(.bottom, 4)
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 18)
    }
}

// MARK: - Onboarding

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    let onFinish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                BrandMark(size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome to Mac Cleaner")
                        .font(Theme.font(26, .heavy))
                    Text("Free up the space your apps leave behind, safely.")
                        .font(Theme.font(14))
                        .foregroundStyle(Theme.inkSecondary)
                }
            }

            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    FeatureTile(glyph: "search", color: Theme.sky, title: "Scan",
                                text: "Finds leftovers from removed apps, caches, logs and old installers.")
                    FeatureTile(glyph: "review", color: Theme.lilac, title: "Review",
                                text: "Only items we're sure about are ticked. The rest waits for you.")
                }
                GridRow {
                    FeatureTile(glyph: "undo", color: Theme.mint, title: "Undo",
                                text: "Nothing is deleted outright. Put anything back from History.")
                    FeatureTile(glyph: "shield", color: Theme.mint, title: "Stay safe",
                                text: "System files, documents, photos, mail and keychains are never touched.")
                }
            }
            .padding(.top, 24)

            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.hasFullDiskAccess ? "You're all set" : "One permission and you're set")
                        .font(Theme.font(14.5, .bold))
                    Text(model.hasFullDiskAccess
                         ? "Full Disk Access is on, so Mac Cleaner can see the data of every app, including sandboxed ones."
                         : "Open System Settings › Privacy & Security › Full Disk Access, then switch on Mac Cleaner. It lets the app see data from sandboxed apps.")
                        .font(Theme.font(13))
                        .foregroundStyle(Theme.inkSecondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    BrandMark(size: 26)
                    Text("Mac Cleaner")
                        .font(Theme.font(13, .semibold))
                    Spacer(minLength: 8)
                    FakeSwitch(isOn: model.hasFullDiskAccess)
                }
                .padding(.horizontal, 12)
                .frame(width: 236, height: 48)
                .card(radius: 12)
                .accessibilityHidden(true)
            }
            .padding(18)
            .background(Theme.softBlue, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.softBlueBorder))
            .padding(.top, 20)

            HStack {
                if !model.hasFullDiskAccess {
                    Button {
                        model.openFullDiskAccessSettings()
                    } label: {
                        PillLabel(title: "Open System Settings", glyph: "shield")
                    }
                    .buttonStyle(PillButtonStyle())
                }
                Spacer()
                Button("Get Started", action: onFinish)
                    .buttonStyle(PillButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 22)
        }
        .padding(28)
        .frame(width: 640)
        .background(Color.white)
        .foregroundStyle(Theme.ink)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissions()
        }
    }
}

private struct FeatureTile: View {
    let glyph: String
    let color: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(glyph: glyph, color: color, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.font(14, .bold))
                Text(text)
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .card(radius: 16, fill: Theme.window)
    }
}

/// A drawing of the System Settings switch, showing the real permission state.
private struct FakeSwitch: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? Theme.toggleOn : Theme.checkboxBorder)
            .frame(width: 38, height: 22)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(Color.white)
                    .frame(width: 18, height: 18)
                    .padding(2)
            }
    }
}
