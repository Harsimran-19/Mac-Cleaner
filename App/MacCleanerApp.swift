import SwiftUI

@main
struct MacCleanerApp: App {
    @State private var model = AppModel()
    @StateObject private var updater = UpdaterController()

    var body: some Scene {
        Window("Mac Cleaner", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1100, minHeight: 720)
                .preferredColorScheme(.light)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                CheckForUpdatesView(updater: updater)
            }
            CommandMenu("Scan") {
                Button("Scan Now") {
                    Task { await model.scan() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.phase != .idle)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .preferredColorScheme(.light)
        }
    }
}
