import AppKit
import CleanerKit
import SwiftUI
import UniformTypeIdentifiers

struct UninstallerView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedAppID: InstalledApp.ID? = nil
    @State private var droppedApp: InstalledApp? = nil
    @State private var searchText = ""
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Uninstaller", subtitle: "Remove an app and everything it stored") {
                SearchPill(prompt: "Search apps", text: $searchText)
            }
            .padding(.horizontal, 28)

            HStack(alignment: .top, spacing: 18) {
                appList
                    .frame(width: 260)
                Group {
                    if let app = selectedApp {
                        UninstallDetailView(app: app)
                            .id(app.id)
                    } else {
                        ChooseAppCard()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 28)
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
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
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: model.isLoadingApps && model.userApps.isEmpty
                 ? "Finding apps…"
                 : "\(Format.count(model.userApps.count, "app")) in Applications")
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 8)

            if model.isLoadingApps && model.userApps.isEmpty {
                MistSpinner(size: 28, lineWidth: 3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredApps.isEmpty {
                Text(verbatim: searchText.isEmpty ? "No apps found." : "No apps match “\(searchText)”.")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.inkSecondary)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredApps) { app in
                            AppListRow(app: app, isSelected: app.id == selectedAppID) {
                                selectedAppID = app.id
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                }
            }

            DropZone(isTargeted: isDropTargeted)
                .padding(12)
        }
        .frame(maxHeight: .infinity)
        .card()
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

// MARK: - App list

private struct AppListRow: View {
    let app: InstalledApp
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                AppIconView(url: app.url, size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(app.name)
                        .font(Theme.font(13.5, isSelected ? .bold : .semibold))
                        .lineLimit(1)
                    if let version = app.version {
                        Text(version)
                            .font(Theme.font(11.5))
                            .foregroundStyle(Theme.inkSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.sidebar)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Theme.ink)
                                .frame(width: 3)
                                .padding(.vertical, 6)
                        }
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.window)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct DropZone: View {
    let isTargeted: Bool

    var body: some View {
        VStack(spacing: 8) {
            IconTile(glyph: "drop", color: isTargeted ? Theme.lilac : Theme.fog, size: 34)
            Text("Drop any app here to remove it with its files")
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(
            isTargeted ? Theme.violetBackground : Theme.window,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isTargeted ? Theme.reclaim : Theme.checkboxBorder, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        )
    }
}

private struct ChooseAppCard: View {
    var body: some View {
        VStack(spacing: 12) {
            IconTile(glyph: "uninstaller", color: Theme.lilac, size: 64)
            Text("Choose an app")
                .font(Theme.font(20, .heavy))
            Text("Pick an app on the left, or drag one here from Finder. Mac Cleaner finds its settings, caches and support files so nothing is left behind.")
                .font(Theme.font(13.5))
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
    }
}

// MARK: - Detail

struct UninstallDetailView: View {
    @Environment(AppModel.self) private var model
    let app: InstalledApp

    @State private var plan: UninstallPlan? = nil
    @State private var selection: Set<String> = []
    @State private var loadError: String? = nil
    @State private var isConfirming = false
    @State private var runningApp: NSRunningApplication? = nil

    var body: some View {
        VStack(spacing: 0) {
            header
            HairlineDivider()

            if let loadError {
                VStack(spacing: 10) {
                    IconTile(glyph: "warn", color: Theme.roseBackground, size: 52, tint: .rose)
                    Text(verbatim: "Can’t uninstall \(app.name)")
                        .font(Theme.font(17, .bold))
                    Text(loadError)
                        .font(Theme.font(13))
                        .foregroundStyle(Theme.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let plan {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        sectionLabel("Application")
                        HairlineDivider()
                        row(plan.appItem, isLocked: true)

                        sectionLabel(plan.relatedItems.isEmpty
                                     ? "Related files"
                                     : "Related files · \(plan.relatedItems.count) found")
                        if plan.relatedItems.isEmpty {
                            HairlineDivider()
                            Text("No other files found. This app kept everything inside its bundle.")
                                .font(Theme.font(13))
                                .foregroundStyle(Theme.inkSecondary)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 14)
                        }
                        ForEach(plan.relatedItems) { item in
                            HairlineDivider()
                            row(item, isLocked: false)
                        }
                    }
                    .padding(.bottom, 8)
                }
                HairlineDivider()
                footer(plan)
            } else {
                VStack(spacing: 14) {
                    MistSpinner(size: 32, lineWidth: 3)
                    Text(verbatim: "Looking for \(app.name)’s files…")
                        .font(Theme.font(13))
                        .foregroundStyle(Theme.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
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
        HStack(alignment: .center, spacing: 16) {
            AppIconView(url: app.url, size: 60)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
                    .font(Theme.font(22, .heavy))
                    .lineLimit(1)
                Text([app.version.map { "Version \($0)" }, app.bundleIdentifier].compactMap { $0 }.joined(separator: " · "))
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                Text(model.displayPath(app.url))
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            runningChip
        }
        .padding(22)
    }

    private var runningChip: some View {
        let isRunning = runningApp != nil
        return HStack(spacing: 6) {
            Circle()
                .fill(isRunning ? Theme.rose : Theme.green)
                .frame(width: 6, height: 6)
            Text(isRunning ? "Running" : "Not running")
        }
        .font(Theme.font(12, .bold))
        .foregroundStyle(isRunning ? Theme.rose : Theme.green)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(isRunning ? Theme.roseBackground : Theme.mint, in: Capsule())
        .fixedSize()
    }

    private func sectionLabel(_ text: String) -> some View {
        SectionLabel(text)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)
    }

    private func row(_ item: CleanableItem, isLocked: Bool) -> some View {
        let isSelected = selection.contains(item.id)
        return HStack(spacing: 12) {
            CheckboxBox(mark: isSelected ? .on : .off, muted: isLocked)
            VStack(alignment: .leading, spacing: 1) {
                (Text(item.locationLabel).foregroundStyle(Theme.inkSecondary)
                    + Text(" · ").foregroundStyle(Theme.inkSecondary)
                    + Text(item.name).font(Theme.font(13, .bold)))
                    .font(Theme.font(13))
                    .lineLimit(1)
                Text(model.displayPath(item))
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 12)
            ConfidenceBadge(confidence: item.confidence)
            Text(Format.bytes(item.sizeInBytes))
                .font(Theme.font(13.5, .bold))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isLocked else { return }
            if isSelected { selection.remove(item.id) } else { selection.insert(item.id) }
        }
        .help(isLocked ? "The app itself is always removed." : item.reason)
        .contextMenu {
            Button("Reveal in Finder") { model.reveal(item.url) }
        }
    }

    private func footer(_ plan: UninstallPlan) -> some View {
        let selectedItems = plan.allItems.filter { selection.contains($0.id) }
        let size = selectedItems.reduce(0) { $0 + $1.sizeInBytes }
        return HStack(spacing: 12) {
            if let running = runningApp {
                Glyph(name: "warn", size: 16, tint: .rose)
                Text(verbatim: "\(app.name) is open. Quit it to uninstall.")
                    .font(Theme.font(13, .semibold))
                    .foregroundStyle(Theme.rose)
                    .lineLimit(1)
                Button("Quit \(app.name)") { running.terminate() }
                    .buttonStyle(PillButtonStyle())
            } else {
                Text(Format.count(selectedItems.count, "item"))
                    .font(Theme.font(13.5, .bold))
                Text(verbatim: "\(Format.bytes(size)) in total")
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 12)
            if model.phase == .cleaning {
                MistSpinner(size: 16, lineWidth: 2)
            }
            Button {
                isConfirming = true
            } label: {
                PillLabel(title: "Uninstall \(app.name)…", glyph: "trash", tint: .white)
            }
            .buttonStyle(PillButtonStyle(kind: .danger))
            .disabled(runningApp != nil || model.phase != .idle)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .confirmationDialog("Uninstall \(app.name)?", isPresented: $isConfirming) {
            Button("Move \(Format.count(selectedItems.count, "item")) to the Trash", role: .destructive) {
                Task { await model.uninstall(selectedItems) }
            }
        } message: {
            Text("The app and the selected files go to the Trash, freeing about \(Format.bytes(size)) once you empty it. You can put them back from History.")
        }
    }

    private func loadPlan() async {
        do {
            let plan = try await model.uninstallPlan(for: app)
            self.plan = plan
            selection = Set(plan.allItems.filter { $0.confidence >= .medium }.map(\.id))
            selection.insert(plan.appItem.id)
        } catch {
            loadError = error.localizedDescription
        }
    }
}
