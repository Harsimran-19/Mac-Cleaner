import AppKit
import CleanerKit
import SwiftUI
import UniformTypeIdentifiers

struct UninstallerView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedAppID: InstalledApp.ID?
    @State private var droppedApp: InstalledApp?
    @State private var searchText = ""
    @State private var isDropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            appList
                .frame(width: 280)
            Divider()
            Group {
                if let app = selectedApp {
                    UninstallDetailView(app: app)
                        .id(app.id)
                } else {
                    ContentUnavailableView {
                        Label("Choose an app", systemImage: "xmark.app")
                    } description: {
                        Text("Pick an app on the left, or drag one here from Finder. Mac Cleaner finds its settings, caches and support files so nothing is left behind.")
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.clear)
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
        .navigationTitle("Uninstaller")
        .task {
            if model.userApps.isEmpty { await model.loadUserApps() }
        }
    }

    private var selectedApp: InstalledApp? {
        if let droppedApp, droppedApp.id == selectedAppID { return droppedApp }
        return model.userApps.first { $0.id == selectedAppID }
    }

    private var filteredApps: [InstalledApp] {
        guard !searchText.isEmpty else { return model.userApps }
        return model.userApps.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    private var appList: some View {
        VStack(spacing: 0) {
            TextField("Search apps", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            if model.isLoadingApps && model.userApps.isEmpty {
                ProgressView("Finding apps…")
                    .frame(maxHeight: .infinity)
            } else {
                List(filteredApps, selection: $selectedAppID) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                            .resizable()
                            .frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(app.name).lineLimit(1)
                            if let version = app.version {
                                Text(version)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .tag(app.id)
                }
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, url.pathExtension == "app", let app = InstalledApp.load(from: url) else { return }
            Task { @MainActor in
                if app.isApple {
                    model.errorMessage = "\(app.name) is part of macOS and can't be removed."
                    return
                }
                droppedApp = app
                selectedAppID = app.id
            }
        }
        return true
    }
}

struct UninstallDetailView: View {
    @Environment(AppModel.self) private var model
    let app: InstalledApp

    @State private var plan: UninstallPlan?
    @State private var selection: Set<String> = []
    @State private var loadError: String?
    @State private var isConfirming = false
    @State private var runningApp: NSRunningApplication?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let loadError {
                ContentUnavailableView("Can't uninstall", systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else if let plan {
                List {
                    Section("Application") {
                        row(plan.appItem)
                    }
                    Section("Related files") {
                        if plan.relatedItems.isEmpty {
                            Text("No other files found.").foregroundStyle(.secondary)
                        }
                        ForEach(plan.relatedItems) { row($0) }
                    }
                }
                footer(plan)
            } else {
                ProgressView("Looking for \(app.name)'s files…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await loadPlan() }
        .onAppear(perform: refreshRunningState)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            refreshRunningState()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            refreshRunningState()
        }
    }

    private func refreshRunningState() {
        runningApp = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).first
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.title2.bold())
                Text([app.version.map { "Version \($0)" }, app.bundleIdentifier].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
                Text(app.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(16)
    }

    private func row(_ item: CleanableItem) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { selection.contains(item.id) },
                set: { if $0 { selection.insert(item.id) } else { selection.remove(item.id) } }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(item.id == plan?.appItem.id)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(item.locationLabel): \(item.name)").lineLimit(1)
                Text(model.displayPath(item))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            ConfidenceBadge(confidence: item.confidence)
            Text(Format.bytes(item.sizeInBytes))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .help(item.reason)
        .contextMenu {
            Button("Reveal in Finder") { model.reveal(item.url) }
        }
    }

    private func footer(_ plan: UninstallPlan) -> some View {
        let selectedItems = plan.allItems.filter { selection.contains($0.id) }
        let size = selectedItems.reduce(0) { $0 + $1.sizeInBytes }
        return HStack {
            if let running = runningApp {
                Label("\(app.name) is open.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Button("Quit \(app.name)") { running.terminate() }
            } else {
                Text("\(selectedItems.count) items · \(Format.bytes(size))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(role: .destructive) {
                isConfirming = true
            } label: {
                Label("Uninstall", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(runningApp != nil || model.phase != .idle)
        }
        .padding(12)
        .background(.bar)
        .confirmationDialog("Uninstall \(app.name)?", isPresented: $isConfirming) {
            Button("Move \(selectedItems.count) items to Trash", role: .destructive) {
                Task { await model.uninstall(selectedItems) }
            }
        } message: {
            Text("The app and the selected files go to the Trash, freeing about \(Format.bytes(size)). You can put them back from History.")
        }
    }

    private func loadPlan() async {
        do {
            let plan = try await model.uninstallPlan(for: app)
            self.plan = plan
            selection = Set(plan.allItems.filter { $0.confidence >= .medium }.map(\.id))
        } catch {
            loadError = error.localizedDescription
        }
    }
}
