import AppKit
import CleanerKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label { Text("General") } icon: { Image("glyph-sliders") } }
            AutomationSettingsView()
                .tabItem { Label { Text("Automation") } icon: { Image("glyph-calendar") } }
            ProSettingsView()
                .tabItem { Label { Text("Pro") } icon: { Image("glyph-star") } }
            PrivacySettingsView()
                .tabItem { Label { Text("Privacy") } icon: { Image("glyph-lock") } }
        }
        .frame(width: 580)
        .background(Theme.window)
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
    }
}

private struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .padding(22)
        }
        .frame(height: 560)
        .background(Theme.window)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var opensAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        @Bindable var model = model
        @Bindable var automation = model.automation

        SettingsPage {
            SettingsCard(title: "Menu bar and login", glyph: "menubar", color: Theme.sky) {
                Toggle(isOn: $automation.showInMenuBar) {
                    SettingText(title: "Show in the menu bar", detail: "Free space at a glance, with one-click cleaning of Safe items.")
                }
                .toggleStyle(MistCheckboxStyle())
                Toggle(isOn: Binding(
                    get: { opensAtLogin },
                    set: { newValue in
                        do {
                            try LoginItem.setEnabled(newValue)
                            opensAtLogin = newValue
                            loginError = nil
                        } catch {
                            loginError = "macOS didn't allow it: \(error.localizedDescription)"
                        }
                    }
                )) {
                    SettingText(title: "Open at login", detail: "Keeps alerts, the leftovers watcher and scheduled cleans working after a restart.")
                }
                .toggleStyle(MistCheckboxStyle())
                if let loginError {
                    Text(loginError).font(Theme.font(12)).foregroundStyle(Theme.rose)
                }
            }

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

        }
    }
}

/// A setting's name and a line that explains it.
private struct SettingText: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.font(13.5, .semibold))
            Text(detail)
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct AutomationSettingsView: View {
    @Environment(AppModel.self) private var model

    private static let weekdays = Calendar.current.weekdaySymbols

    var body: some View {
        @Bindable var automation = model.automation
        let isPro = model.pro.isUnlocked

        SettingsPage {
            SettingsCard(title: "Clean automatically", glyph: "calendar", color: Theme.mint, badge: isPro ? nil : "Pro") {
                Toggle(isOn: $automation.autoCleanEnabled) {
                    SettingText(title: "Clean on a schedule", detail: "Runs quietly while Mac Cleaner is open or in the menu bar. Turn on Open at login so it keeps running after a restart.")
                }
                .toggleStyle(MistCheckboxStyle())
                .disabled(!isPro)

                HStack(spacing: 8) {
                    Text("Every")
                    Picker("Every", selection: $automation.frequency) {
                        ForEach(AutomationSettings.Frequency.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    if automation.frequency == .weekly {
                        Text("on")
                        Picker("Day", selection: $automation.weekday) {
                            ForEach(1...7, id: \.self) { Text(Self.weekdays[$0 - 1]).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    } else if automation.frequency == .monthly {
                        Text("on the 1st")
                    }
                    Text("at")
                    Picker("Hour", selection: $automation.hour) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text(Self.hourTitle(hour)).tag(hour)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .font(Theme.font(13))
                .disabled(!isPro || !automation.autoCleanEnabled)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AutomationSettings.schedulableCategories) { category in
                        Toggle(isOn: Binding(
                            get: { automation.categories.contains(category) },
                            set: { on in
                                if on { automation.categories.insert(category) } else { automation.categories.remove(category) }
                            }
                        )) {
                            Text(category.title).font(Theme.font(13))
                        }
                        .toggleStyle(MistCheckboxStyle())
                    }
                }
                .padding(.leading, 4)
                .disabled(!isPro || !automation.autoCleanEnabled)

                Text("Only items marked Safe are cleaned on a schedule, and they go to the Trash, so you can put them back.")
                    .font(Theme.font(12.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !automation.autoCleanRuns.isEmpty {
                    HairlineDivider().padding(.vertical, 2)
                    SectionLabel("Recent automatic cleans")
                    ForEach(automation.autoCleanRuns.prefix(4)) { run in
                        HStack {
                            Text(Format.dayAndTime(run.date) + (run.plannedDate == nil ? "" : " · ran late, your Mac was asleep"))
                                .font(Theme.font(12.5))
                                .foregroundStyle(Theme.inkSecondary)
                            Spacer()
                            Text(Format.bytes(run.bytes)).font(Theme.font(12.5, .bold))
                        }
                    }
                }
            }

            SettingsCard(title: "Leftovers watcher", glyph: "eye", color: Theme.lilac, badge: isPro ? nil : "Pro") {
                Toggle(isOn: Binding(
                    get: { automation.watcherEnabled },
                    set: { automation.watcherEnabled = $0; model.background?.restartWatcher() }
                )) {
                    SettingText(title: "Watch for apps moved to the Trash", detail: "Offers to remove an app's leftovers right after you delete it. It never removes anything on its own.")
                }
                .toggleStyle(MistCheckboxStyle())
                .disabled(!isPro)
            }

            SettingsCard(title: "Low storage alerts", glyph: "bell", color: Theme.sky) {
                Toggle(isOn: $automation.lowStorageAlerts) {
                    SettingText(title: "Alert me when free space runs low", detail: "One notification, never a stream of them.")
                }
                .toggleStyle(MistCheckboxStyle())
                HStack {
                    Text("Alert below \(automation.lowStorageThresholdGB) GB free").font(Theme.font(13))
                    Spacer()
                    Stepper("GB", value: $automation.lowStorageThresholdGB, in: 5...200, step: 5)
                        .labelsHidden()
                }
                .disabled(!automation.lowStorageAlerts)
            }
        }
    }

    static func hourTitle(_ hour: Int) -> String {
        var components = DateComponents()
        components.hour = hour
        let date = Calendar.current.date(from: components) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

private struct ProSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let pro = model.pro
        SettingsPage {
            switch pro.state {
            case .testBuild:
                SettingsCard(title: "Test build", glyph: "star", color: Theme.lilac) {
                    Text("Every Pro feature is on in this build, because no store is set up yet. Once licensing is configured, Pro is a one-time purchase of \(pro.price).")
                        .font(Theme.font(12.5))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .pro(let email):
                SettingsCard(title: "Mac Cleaner Pro", glyph: "star", color: Theme.lilac) {
                    Text("Pro is unlocked on this Mac. Thank you!").font(Theme.font(13.5, .semibold))
                    if let email {
                        Text("Licensed to \(email)").font(Theme.font(12.5)).foregroundStyle(Theme.inkSecondary)
                    }
                    if let key = pro.maskedKey {
                        Text("License key \(key)").font(Theme.font(12.5)).foregroundStyle(Theme.inkSecondary)
                    }
                    Button("Deactivate on This Mac") { Task { await pro.deactivate() } }
                        .buttonStyle(PillButtonStyle())
                        .disabled(pro.isWorking)
                    Text("Frees this Mac's activation so you can use the key on another Mac.")
                        .font(Theme.font(12))
                        .foregroundStyle(Theme.inkSecondary)
                }
            case .free:
                UpgradeCard()
            }
        }
    }
}

private struct PrivacySettingsView: View {
    @Environment(AppModel.self) private var model
    @EnvironmentObject private var updater: UpdaterController

    var body: some View {
        @Bindable var crashReports = model.crashReports

        SettingsPage {
            SettingsCard(title: "Everything stays on your Mac", glyph: "lock", color: Theme.mint) {
                Text("No analytics. Scans never leave your computer. The only things Mac Cleaner ever sends are the update check, license checks for Pro, and crash reports you agree to send.")
                    .font(Theme.font(12.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard(title: "Crash reports", glyph: "bug", color: Theme.lilac) {
                HStack {
                    SettingText(title: "If Mac Cleaner ever crashes", detail: "It asks before sending a report.")
                    Spacer()
                    Picker("Crash reports", selection: $crashReports.policy) {
                        ForEach(CrashReporter.Policy.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Text("A report holds the app version, your macOS version and where in the code the crash happened. It never includes file names, folder paths or anything Mac Cleaner found on your Mac.")
                    .font(Theme.font(12.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard(title: "Updates", glyph: "sparkle", color: Theme.sky) {
                if updater.isConfigured {
                    Toggle(isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.automaticallyChecksForUpdates = $0 }
                    )) {
                        SettingText(title: "Check for updates automatically", detail: "Asks before installing. Only sends the app and macOS version.")
                    }
                    .toggleStyle(MistCheckboxStyle())
                    Button("Check Now") { updater.checkForUpdates() }
                        .buttonStyle(PillButtonStyle())
                        .disabled(!updater.canCheckForUpdates)
                } else {
                    Text("Automatic updates turn on once an update feed is set up. Until then, download new versions from the website.")
                        .font(Theme.font(12.5))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    let glyph: String
    let color: Color
    var badge: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconTile(glyph: glyph, color: color, size: 28)
                Text(title)
                    .font(Theme.font(15, .bold))
                if let badge {
                    Text(badge)
                        .font(Theme.font(11, .bold))
                        .foregroundStyle(Theme.violet)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Theme.violetBackground, in: Capsule())
                }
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
                                text: "System files, mail and keychains are never touched. Your own files go only when you pick them.")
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
