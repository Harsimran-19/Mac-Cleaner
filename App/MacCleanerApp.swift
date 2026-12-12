import AppKit
import SwiftUI

@main
struct MacCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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
                .environmentObject(updater)
                .preferredColorScheme(.light)
        }

        MenuBarExtra(isInserted: Binding(
            get: { model.automation.showInMenuBar },
            set: { model.automation.showInMenuBar = $0 }
        )) {
            MenuBarView()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Keeps Mac Cleaner running in the menu bar after its window closes, so alerts,
/// the leftovers watcher and scheduled cleans keep working.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: "showInMenuBar")
    }
}
