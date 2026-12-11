import AppKit
import CleanerKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        Form {
            Section("Scanning") {
                Toggle("Show items that need a closer look", isOn: $model.showLowConfidence)
                Text("These are folders Mac Cleaner can't link to a removed app with certainty, such as data from command-line tools. They are never selected automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Stepper(value: $model.recentActivityDays, in: 0...30) {
                    Text("Treat items changed in the last \(model.recentActivityDays) days as in use")
                }
            }

            Section("Permissions") {
                LabeledContent("Full Disk Access") {
                    HStack {
                        Image(systemName: model.hasFullDiskAccess ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(model.hasFullDiskAccess ? .green : .orange)
                        Text(model.hasFullDiskAccess ? "On" : "Off")
                    }
                }
                HStack {
                    Button("Open System Settings") { model.openFullDiskAccessSettings() }
                    Button("Check Again") { model.refreshPermissions() }
                }
            }

            Section("Privacy") {
                Text("Mac Cleaner works entirely on your Mac. It doesn't collect analytics or send your file list anywhere. The only network request is the optional update check.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding(.vertical, 8)
    }
}

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    let onFinish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 36))
                    .foregroundStyle(.tint)
                Text("Welcome to Mac Cleaner")
                    .font(.largeTitle.bold())
            }

            VStack(alignment: .leading, spacing: 14) {
                point("magnifyingglass", "Scan", "Finds files left behind by apps you removed, plus caches, logs, developer files and old installers.")
                point("checklist", "Review", "Only items Mac Cleaner is sure about are selected. Everything else waits for your decision.")
                point("arrow.uturn.backward", "Undo", "Nothing is deleted outright. Items go to the Trash and can be put back from History.")
                point("lock.shield", "Stay safe", "macOS system files, your documents, photos, mail and keychains are never touched.")
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Turn on Full Disk Access").font(.headline)
                Text("To see data from sandboxed apps, Mac Cleaner needs Full Disk Access. Open System Settings, go to Privacy & Security › Full Disk Access, and switch on Mac Cleaner. You can do this later from Settings.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open System Settings") { model.openFullDiskAccessSettings() }
                    if model.hasFullDiskAccess {
                        Label("Full Disk Access is on", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Get Started", action: onFinish)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(28)
        .frame(width: 560)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissions()
        }
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
