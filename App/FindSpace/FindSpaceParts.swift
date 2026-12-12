import AppKit
import CleanerKit
import ImageIO
import SwiftUI

// MARK: - File kinds

extension FileKind {
    var glyph: String {
        switch self {
        case .video: return "video"
        case .diskImage: return "installers"
        case .archive: return "archive"
        case .audio: return "music"
        case .image: return "photo"
        case .document: return "doc"
        case .other: return "doc"
        }
    }

    var tileColor: Color {
        switch self {
        case .video, .diskImage: return Theme.sky
        case .audio: return Theme.lilac
        case .image: return Theme.mint
        case .archive, .document, .other: return Theme.fog
        }
    }

    var chartColor: Color {
        switch self {
        case .video: return Color(hex: 0x6FA4F5)
        case .diskImage: return Color(hex: 0x8E9BF5)
        case .archive: return Color(hex: 0xA9B0C4)
        case .audio: return Color(hex: 0xB89CF2)
        case .image: return Color(hex: 0x5CC896)
        case .document: return Color(hex: 0x7FB6F2)
        case .other: return Color(hex: 0x74D1A6)
        }
    }
}

// MARK: - Controls

/// One choice in a menu pill or segmented control.
struct PillOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var detail: String?

    var id: Value { value }
}

/// A pill-shaped menu, such as "Over 500 MB", with an optional icon in front.
struct MenuPill<Value: Hashable>: View {
    var glyph: String?
    let title: String
    let options: [PillOption<Value>]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 7) {
            if let glyph {
                Glyph(name: glyph, size: 15)
            }
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options) { option in
                        Text(option.title).tag(option.value)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(title)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .font(Theme.font(13, .semibold))
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Color.white, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.controlBorder))
    }
}

/// A filter chip. The selected chip is filled with ink.
struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.font(13, .semibold))
                .foregroundStyle(isSelected ? Color.white : Theme.ink)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(isSelected ? Theme.ink : Color.white, in: Capsule())
                .overlay(Capsule().strokeBorder(isSelected ? Theme.ink : Theme.controlBorder))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Two or three options in a grey capsule; the chosen one sits on white.
struct SegmentedPills<Value: Hashable>: View {
    let options: [PillOption<Value>]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    HStack(spacing: 6) {
                        Text(option.title)
                            .font(Theme.font(13, isSelected ? .bold : .medium))
                        if let detail = option.detail {
                            Text(detail)
                                .font(Theme.font(12, .semibold))
                                .foregroundStyle(Theme.inkSecondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .background {
                        if isSelected {
                            Capsule().fill(Color.white)
                                .overlay(Capsule().strokeBorder(Theme.border))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.fog.opacity(0.7), in: Capsule())
    }
}

/// A soft blue note with an info icon.
struct InfoBanner: View {
    let text: String
    var glyph = "info"

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Glyph(name: glyph, size: 16)
            Text(text)
                .font(Theme.font(13))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Theme.softBlue, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.softBlueBorder))
    }
}

/// The floating bar at the bottom of a Find Space page.
struct SelectionBar<Extra: View>: View {
    @Environment(AppModel.self) private var model
    let count: Int
    let noun: String
    var plural: String?
    let bytes: Int64
    var note: String?
    let items: () -> [CleanableItem]
    @ViewBuilder var extra: Extra
    @State private var isConfirming = false

    var body: some View {
        HStack(spacing: 12) {
            Text("\(Format.count(count, noun, plural: plural)) selected")
                .font(Theme.font(13.5, .bold))
                .lineLimit(1)
            Text(verbatim: count == 0
                 ? "Tick what you want to remove"
                 : "\(Format.bytes(bytes)) will be moved to the Trash" + (note.map { " · \($0)" } ?? ""))
                .font(Theme.font(13))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 12)
            if model.phase == .cleaning {
                MistSpinner(size: 16, lineWidth: 2)
            }
            extra
            Button {
                isConfirming = true
            } label: {
                PillLabel(title: "Move to Trash…", glyph: "trash", tint: .white)
            }
            .buttonStyle(PillButtonStyle(kind: .primary))
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(count == 0 || model.phase != .idle)
        }
        .padding(.leading, 22)
        .padding(.trailing, 10)
        .frame(height: 56)
        .background(Color.white, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.border))
        .shadow(color: Theme.ink.opacity(0.08), radius: 16, y: 6)
        .confirmationDialog("Move \(Format.count(count, noun, plural: plural)) to the Trash?", isPresented: $isConfirming) {
            Button("Move to Trash", role: .destructive) {
                let selected = items()
                Task { await model.trashFound(selected) }
            }
        } message: {
            Text("These are your own files. They stay in the Trash until you empty it, and you can put them back from History.")
        }
    }
}

/// What a Find Space page shows before its first scan, while scanning, and when nothing turned up.
struct ScanStateCard: View {
    let glyph: String
    let color: Color
    let title: String
    let message: String
    let status: FindSpaceModel.Status
    var progressNoun = "files checked"
    var progressIsBytes = false
    let start: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if case .scanning(let progress) = status {
                MistSpinner(size: 54, lineWidth: 5)
                Text("Looking…")
                    .font(Theme.font(20, .heavy))
                Text(progress == 0 ? "Starting" : progressIsBytes
                     ? "\(Format.bytes(progress)) measured"
                     : "\(Int(progress).formatted()) \(progressNoun)")
                    .font(Theme.font(13.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .monospacedDigit()
            } else {
                IconTile(glyph: glyph, color: color, size: 64)
                Text(title)
                    .font(Theme.font(20, .heavy))
                Text(message)
                    .font(Theme.font(13.5))
                    .foregroundStyle(Theme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: start) {
                    PillLabel(title: status == .done ? "Scan Again" : "Start Scan", glyph: "search", tint: .white)
                }
                .buttonStyle(PillButtonStyle(kind: .primary, large: true))
                .padding(.top, 6)
            }
        }
        .padding(.vertical, 48)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
        .card()
    }
}

/// "Scan Again" in a page header, which turns into a spinner while scanning.
struct RescanPill: View {
    let status: FindSpaceModel.Status
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if case .scanning = status {
                    MistSpinner(size: 14, lineWidth: 2)
                } else {
                    Glyph(name: "search", size: 15)
                }
                Text(status == .idle ? "Scan" : "Scan Again")
            }
        }
        .buttonStyle(PillButtonStyle())
    }
}

// MARK: - Thumbnails

/// A photo thumbnail, made off the main thread and cached.
struct PhotoThumbnail: View {
    let url: URL
    var maxPixels: CGFloat = 320
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Theme.fog
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        }
        .clipped()
        .task(id: url) {
            image = await ThumbnailCache.shared.thumbnail(for: url, maxPixels: maxPixels)
        }
    }
}

final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSURL, NSImage>()

    init() {
        cache.countLimit = 600
    }

    func thumbnail(for url: URL, maxPixels: CGFloat) async -> NSImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }.value
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
}

extension Format {
    /// "Opened 8 months ago", or "Never opened" when macOS has no date.
    static func lastOpened(_ date: Date?) -> String {
        guard let date else { return "Never opened" }
        return "Opened \(RelativeAge.describe(from: date)) ago"
    }

    static func shortDate(_ date: Date?) -> String {
        guard let date else { return "Unknown date" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}
