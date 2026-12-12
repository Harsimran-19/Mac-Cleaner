import AppKit
import MetricKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// A crash report as Mac Cleaner stores and sends it. It holds the app and macOS versions and where in the
/// code the crash happened, never file names, folder paths or anything a scan found.
struct CrashReport: Codable, Identifiable, Hashable {
    let id: UUID
    let date: Date
    let appVersion: String
    let osVersion: String
    let signal: Int?
    let exceptionType: Int?
    let exceptionCode: Int?
    let terminationReason: String?
    /// MetricKit's call stack tree, as JSON: binary names, UUIDs and offsets.
    let callStack: String

    var summary: String {
        var parts = ["Mac Cleaner \(appVersion)", osVersion]
        if let signal { parts.append("signal \(signal)") }
        if let exceptionType { parts.append("exception type \(exceptionType)") }
        return parts.joined(separator: " · ")
    }

    func json() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(self)) ?? Data()
    }
}

/// Collects crash reports from MetricKit, which macOS hands over the next time the app opens,
/// and asks before sending any of them.
@MainActor
@Observable
final class CrashReporter {
    enum Policy: String, CaseIterable, Identifiable {
        case ask
        case always
        case never

        var id: String { rawValue }
        var title: String {
            switch self {
            case .ask: return "Ask each time"
            case .always: return "Always send"
            case .never: return "Never send"
            }
        }
    }

    private(set) var pending: [CrashReport] = []
    var policy: Policy {
        didSet { UserDefaults.standard.set(policy.rawValue, forKey: "crashReportPolicy") }
    }
    let endpoint: URL?
    @ObservationIgnored private var subscriber: Subscriber?

    var canSend: Bool { endpoint != nil }

    init() {
        policy = Policy(rawValue: UserDefaults.standard.string(forKey: "crashReportPolicy") ?? "") ?? .ask
        let configured = (Bundle.main.object(forInfoDictionaryKey: "MCCrashReportURL") as? String ?? "")
            .trimmingCharacters(in: .whitespaces)
        endpoint = URL(string: configured).flatMap { $0.scheme == "https" ? $0 : nil }
        pending = Self.loadPending()
    }

    func start() {
        let subscriber = Subscriber { [weak self] reports in
            Task { @MainActor in self?.received(reports) }
        }
        self.subscriber = subscriber
        MXMetricManager.shared.add(subscriber)
    }

    private func received(_ reports: [CrashReport]) {
        guard !reports.isEmpty, policy != .never else { return }
        pending.append(contentsOf: reports)
        savePending()
        if policy == .always, canSend {
            Task { await sendAll() }
        }
    }

    func sendAll() async {
        guard let endpoint else { return }
        var unsent: [CrashReport] = []
        for report in pending {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = report.json()
            request.timeoutInterval = 20
            let status = (try? await URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode ?? 0
            if !(200..<300).contains(status) { unsent.append(report) }
        }
        pending = unsent
        savePending()
    }

    func discardAll() {
        pending = []
        savePending()
    }

    /// Saves the reports as a JSON file the user can attach to an email or an issue.
    func saveAll() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Mac Cleaner crash report.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(pending).write(to: url, options: .atomic)
        discardAll()
    }

    // MARK: Storage

    private static var storeURL: URL {
        HistoryStoreLocation.folder.appendingPathComponent("CrashReports.json")
    }

    private static func loadPending() -> [CrashReport] {
        guard let data = try? Data(contentsOf: storeURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CrashReport].self, from: data)) ?? []
    }

    private func savePending() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: Self.storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(pending).write(to: Self.storeURL, options: .atomic)
    }

    /// Receives MetricKit payloads on a background queue.
    private final class Subscriber: NSObject, MXMetricManagerSubscriber {
        let onReports: @Sendable ([CrashReport]) -> Void

        init(onReports: @escaping @Sendable ([CrashReport]) -> Void) {
            self.onReports = onReports
        }

        func didReceive(_ payloads: [MXDiagnosticPayload]) {
            let reports = payloads.flatMap { payload in
                (payload.crashDiagnostics ?? []).map { crash in
                    CrashReport(
                        id: UUID(),
                        date: payload.timeStampEnd,
                        appVersion: crash.applicationVersion,
                        osVersion: crash.metaData.osVersion,
                        signal: crash.signal?.intValue,
                        exceptionType: crash.exceptionType?.intValue,
                        exceptionCode: crash.exceptionCode?.intValue,
                        terminationReason: crash.terminationReason,
                        callStack: String(data: crash.callStackTree.jsonRepresentation(), encoding: .utf8) ?? ""
                    )
                }
            }
            onReports(reports)
        }
    }
}

/// Where Mac Cleaner keeps its own files.
enum HistoryStoreLocation {
    static var folder: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "MacCleaner")
    }
}

/// "Mac Cleaner quit unexpectedly last time": asks before sending.
struct CrashReportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showsDetails = false
    @State private var alwaysSend = false

    var body: some View {
        let reporter = model.crashReports
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(glyph: "bug", color: Theme.lilac, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Mac Cleaner quit unexpectedly last time").font(Theme.font(17, .heavy))
                    Text(reporter.canSend
                         ? "Sending the report helps fix the problem. It contains no file names or personal data."
                         : "You can save the report and send it to the developer. It contains no file names or personal data.")
                        .font(Theme.font(13))
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if showsDetails, let report = reporter.pending.first {
                ScrollView {
                    Text(String(data: report.json(), encoding: .utf8) ?? "")
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 180)
                .padding(10)
                .background(Theme.window, in: RoundedRectangle(cornerRadius: 10))
            }
            if reporter.canSend {
                Toggle("Always send without asking", isOn: $alwaysSend)
                    .toggleStyle(MistCheckboxStyle())
                    .font(Theme.font(13))
            }
            HStack(spacing: 8) {
                Button(showsDetails ? "Hide Report" : "Show Report") { showsDetails.toggle() }
                    .buttonStyle(PillButtonStyle())
                Spacer()
                Button("Don't Send") {
                    reporter.discardAll()
                    dismiss()
                }
                .buttonStyle(PillButtonStyle())
                if reporter.canSend {
                    Button("Send Report") {
                        if alwaysSend { reporter.policy = .always }
                        Task { await reporter.sendAll() }
                        dismiss()
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                } else {
                    Button("Save Report…") {
                        reporter.saveAll()
                        dismiss()
                    }
                    .buttonStyle(PillButtonStyle(kind: .primary))
                }
            }
        }
        .padding(22)
        .frame(width: 500)
        .background(Theme.window)
        .foregroundStyle(Theme.ink)
    }
}
