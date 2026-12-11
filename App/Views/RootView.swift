import AppKit
import CleanerKit
import SwiftUI

enum SidebarItem: Hashable {
    case overview
    case category(CleanupCategory)
    case uninstaller
    case history
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var sidebarSelection: SidebarItem? = .overview
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            List(selection: $sidebarSelection) {
                Label("Overview", systemImage: "sparkles")
                    .tag(SidebarItem.overview)

                Section("Clean Up") {
                    ForEach(CleanupCategory.allCases) { category in
                        HStack {
                            Label(category.title, systemImage: category.symbolName)
                            Spacer()
                            if model.report != nil {
                                Text(Format.bytes(model.totalSize(in: category)))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(SidebarItem.category(category))
                    }
                }

                Section("Tools") {
                    Label("Uninstaller", systemImage: "xmark.app")
                        .tag(SidebarItem.uninstaller)
                    Label("History", systemImage: "clock.arrow.circlepath")
                        .tag(SidebarItem.history)
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        } detail: {
            VStack(spacing: 0) {
                if !model.hasFullDiskAccess {
                    PermissionBanner()
                }
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissions()
        }
        .sheet(isPresented: Binding(
            get: { !hasCompletedOnboarding },
            set: { if !$0 { hasCompletedOnboarding = true } }
        )) {
            OnboardingView { hasCompletedOnboarding = true }
                .environment(model)
        }
        .sheet(item: $model.lastOutcome) { outcome in
            CleanupResultView(outcome: outcome)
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
        switch sidebarSelection ?? .overview {
        case .overview:
            OverviewView(sidebarSelection: $sidebarSelection)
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

struct PermissionBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Full Disk Access is off")
                    .fontWeight(.semibold)
                Text("Mac Cleaner can't see some app data without it, such as the containers of sandboxed apps, so it may miss leftovers.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open System Settings") { model.openFullDiskAccessSettings() }
            Button("Check Again") { model.refreshPermissions() }
        }
        .padding(12)
        .background(Color.orange.opacity(0.12))
    }
}

struct CleanupResultView: View {
    let outcome: CleanupOutcome
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label {
                Text(outcome.movedCount == 0 ? "Nothing was moved" : "Moved \(outcome.movedCount) items to the Trash")
                    .font(.title2.bold())
            } icon: {
                Image(systemName: outcome.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(outcome.failures.isEmpty ? .green : .orange)
            }

            if outcome.movedCount > 0 {
                Text("About \(Format.bytes(outcome.freedBytes)) will be freed when you empty the Trash. Until then you can put everything back from History.")
                    .foregroundStyle(.secondary)
            }

            if !outcome.failures.isEmpty {
                Text("\(outcome.failures.count) items couldn't be moved:")
                    .fontWeight(.semibold)
                List(outcome.failures) { failure in
                    VStack(alignment: .leading) {
                        Text(failure.url.lastPathComponent)
                        Text(failure.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 120, maxHeight: 240)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}
