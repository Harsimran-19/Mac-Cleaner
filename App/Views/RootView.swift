import AppKit
import CleanerKit
import SwiftUI

enum SidebarItem: Hashable {
    case overview
    case largeFiles
    case duplicates
    case diskMap
    case category(CleanupCategory)
    case uninstaller
    case history
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SidebarItem = .overview
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model

        HStack(spacing: 0) {
            Sidebar(selection: $selection)
                .frame(width: 252)
            Rectangle()
                .fill(Theme.sidebarBorder)
                .frame(width: 1)
            detail
                .padding(.top, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.window)
        }
        // The title bar is hidden: the sidebar and page headers sit right under the traffic lights.
        .ignoresSafeArea(.container, edges: .top)
        .foregroundStyle(Theme.ink)
        .font(Theme.font(13))
        .tint(Theme.ink)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissions()
        }
        .onAppear {
            model.openMainWindow = { openWindow(id: "main") }
            if let page = model.requestedPage {
                selection = page
                model.requestedPage = nil
            }
        }
        .onChange(of: model.requestedPage) { _, page in
            guard let page else { return }
            selection = page
            model.requestedPage = nil
        }
        .sheet(isPresented: Binding(
            get: { hasCompletedOnboarding && model.crashReports.policy == .ask && !model.crashReports.pending.isEmpty },
            set: { if !$0 { model.crashReports.discardAll() } }
        )) {
            CrashReportSheet()
                .environment(model)
        }
        .sheet(isPresented: Binding(
            get: { !hasCompletedOnboarding },
            set: { if !$0 { hasCompletedOnboarding = true } }
        )) {
            OnboardingView { hasCompletedOnboarding = true }
                .environment(model)
        }
        .sheet(item: $model.lastOutcome) { outcome in
            CleanupResultView(outcome: outcome) {
                model.lastOutcome = nil
                selection = .history
            }
            .environment(model)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .overview:
            OverviewView(selection: $selection)
        case .largeFiles:
            if model.pro.isUnlocked {
                LargeFilesView()
            } else {
                UpgradeView(title: "Large & Old Files", glyph: "bigfile",
                            pitch: "Find big files you haven't opened in months, such as old videos, disk images and archives, and remove the ones you no longer need.")
            }
        case .duplicates:
            if model.pro.isUnlocked {
                DuplicatesView()
            } else {
                UpgradeView(title: "Duplicates", glyph: "duplicates",
                            pitch: "Find files you have twice and photos that are near-copies of each other. One copy of everything always stays.")
            }
        case .diskMap:
            if model.pro.isUnlocked {
                DiskMapView(selection: $selection)
            } else {
                UpgradeView(title: "Disk Map", glyph: "diskmap",
                            pitch: "See your whole Mac drawn to scale, so you can spot what fills it at a glance and jump straight to what's safe to clean.")
            }
        case .category(let category):
            CategoryView(category: category)
                .id(category)
        case .uninstaller:
            UninstallerView()
        case .history:
            HistoryView()
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Binding var selection: SidebarItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark(size: 30)
                Text("Mac Cleaner")
                    .font(Theme.font(15, .bold))
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    SidebarRow(title: "Overview", glyph: "overview", isSelected: selection == .overview) {
                        selection = .overview
                    }

                    SidebarHeading("Find space")
                    SidebarRow(
                        title: "Large & Old Files",
                        glyph: "bigfile",
                        trailing: model.findSpace.largeFiles.map { files in Format.bytes(files.reduce(0) { $0 + $1.sizeInBytes }) },
                        isLocked: !model.pro.isUnlocked,
                        isSelected: selection == .largeFiles
                    ) {
                        selection = .largeFiles
                    }
                    SidebarRow(
                        title: "Duplicates",
                        glyph: "duplicates",
                        trailing: model.findSpace.duplicateGroups.map { _ in Format.bytes(model.findSpace.duplicateReclaimable) },
                        isLocked: !model.pro.isUnlocked,
                        isSelected: selection == .duplicates
                    ) {
                        selection = .duplicates
                    }
                    SidebarRow(title: "Disk Map", glyph: "diskmap", isLocked: !model.pro.isUnlocked, isSelected: selection == .diskMap) {
                        selection = .diskMap
                    }

                    SidebarHeading("Clean up")
                    ForEach(CleanupCategory.cleanupCategories) { category in
                        SidebarRow(
                            title: category.shortTitle,
                            glyph: category.glyph,
                            trailing: model.report == nil ? nil : Format.bytes(model.totalSize(in: category)),
                            isSelected: selection == .category(category)
                        ) {
                            selection = .category(category)
                        }
                    }

                    SidebarHeading("Tools")
                    SidebarRow(title: "Uninstaller", glyph: "uninstaller", isSelected: selection == .uninstaller) {
                        selection = .uninstaller
                    }
                    SidebarRow(title: "History", glyph: "history", isSelected: selection == .history) {
                        selection = .history
                    }
                }
                .padding(.bottom, 12)
            }

            Button {
                openSettings()
            } label: {
                if model.hasFullDiskAccess {
                    StatusChip(
                        text: "Full Disk Access is on",
                        glyph: "shield",
                        tint: .green,
                        foreground: Theme.green,
                        background: Theme.mint
                    )
                } else {
                    StatusChip(
                        text: "Full Disk Access is off",
                        glyph: "warn",
                        tint: .rose,
                        foreground: Theme.rose,
                        background: Theme.roseBackground
                    )
                }
            }
            .buttonStyle(.plain)
            .help(model.hasFullDiskAccess
                  ? "Mac Cleaner can see the data of every app."
                  : "Without Full Disk Access, Mac Cleaner can't see the data of sandboxed apps. Click to open Settings.")
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
        .padding(.top, 48)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar)
    }
}

private struct SidebarHeading: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        SectionLabel(text)
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 5)
    }
}

private struct SidebarRow: View {
    let title: String
    let glyph: String
    var trailing: String?
    /// Shows a Pro badge instead of the trailing text.
    var isLocked = false
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Glyph(name: glyph, size: 17)
                Text(title)
                    .font(Theme.font(13.5, isSelected ? .bold : .medium))
                    .lineLimit(1)
                Spacer(minLength: 6)
                if isLocked {
                    Text("PRO")
                        .font(Theme.font(10, .bold))
                        .foregroundStyle(Theme.violet)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Theme.violetBackground, in: Capsule())
                } else if let trailing {
                    Text(trailing)
                        .font(Theme.font(12, .medium))
                        .foregroundStyle(Theme.inkSecondary)
                        .monospacedDigit()
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Theme.border)
                        )
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.55))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .padding(.horizontal, 12)
        .padding(.vertical, 1)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
