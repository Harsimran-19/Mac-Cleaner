import AppKit
import CleanerKit
import SwiftUI

// The "Serene Mist" design language: flat surfaces in four soft colours, deep indigo ink,
// Plus Jakarta Sans, pill buttons and a custom icon set (Assets.xcassets/Icons).
// No gradients: every surface is a single solid colour.

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

enum Theme {
    // Palette
    static let sky = Color(hex: 0xB9D8FF)
    static let lilac = Color(hex: 0xD8C5FF)
    static let mint = Color(hex: 0xD8F8E7)
    static let fog = Color(hex: 0xE6E9F0)

    // Ink and surfaces
    static let ink = Color(hex: 0x3D3D66)
    static let inkSecondary = Color(hex: 0x5B5B80)
    static let window = Color(hex: 0xF7F8FB)
    static let sidebar = Color(hex: 0xEEF0F5)
    static let sidebarBorder = Color(hex: 0xE1E4EC)
    static let card = Color.white
    static let border = Color(hex: 0xE3E6EF)
    static let controlBorder = Color(hex: 0xD9DCE7)
    static let divider = Color(hex: 0x3D3D66, opacity: 0.10)
    static let softBlue = Color(hex: 0xEEF3FF)
    static let softBlueBorder = Color(hex: 0xDCE6FA)

    // Status
    static let green = Color(hex: 0x1E6B49)
    static let rose = Color(hex: 0x9B2C45)
    static let roseBackground = Color(hex: 0xFFE3E8)
    static let violet = Color(hex: 0x5B3FA8)
    static let violetBackground = Color(hex: 0xECE3FF)
    static let diskUsed = Color(hex: 0xA2A9C2)
    static let checkboxBorder = Color(hex: 0xA9ACC4)
    static let checkboxMuted = Color(hex: 0x8C8CB0)

    static let reclaim = Color(hex: 0xA98AF0)
    static let toggleOn = Color(hex: 0x34B47A)

    /// Plus Jakarta Sans ships as five static weights (App/Fonts), registered through
    /// ATSApplicationFontsPath, so each weight is picked by its PostScript name.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.custom(fontName(for: weight), size: size)
    }

    static func fontName(for weight: Font.Weight) -> String {
        switch weight {
        case .medium: return "PlusJakartaSans-Medium"
        case .semibold: return "PlusJakartaSans-SemiBold"
        case .bold: return "PlusJakartaSans-Bold"
        case .heavy, .black: return "PlusJakartaSans-ExtraBold"
        default: return "PlusJakartaSans-Regular"
        }
    }
}

extension CleanupCategory {
    var glyph: String {
        switch self {
        case .appLeftovers: return "leftovers"
        case .caches: return "caches"
        case .logs: return "logs"
        case .developer: return "developer"
        case .installers: return "installers"
        case .mailAttachments: return "mail"
        case .backups: return "backups"
        case .largeFiles: return "bigfile"
        case .duplicates: return "duplicates"
        }
    }

    var shortTitle: String {
        self == .logs ? "Logs" : title
    }

    var tileColor: Color {
        switch self {
        case .appLeftovers: return Theme.lilac
        case .caches: return Theme.sky
        case .logs: return Theme.fog
        case .developer: return Theme.mint
        case .installers: return Theme.sky
        case .mailAttachments: return Theme.sky
        case .backups: return Theme.fog
        case .largeFiles: return Theme.lilac
        case .duplicates: return Theme.mint
        }
    }

    /// Stronger shades for charts and progress bars, so segments stay distinguishable.
    var chartColor: Color {
        switch self {
        case .appLeftovers: return Color(hex: 0xA98AF0)
        case .caches: return Color(hex: 0x6FA4F5)
        case .logs: return Color(hex: 0xA9B0C4)
        case .developer: return Color(hex: 0x5CC896)
        case .installers: return Color(hex: 0x8E9BF5)
        case .mailAttachments: return Color(hex: 0x7FB6F2)
        case .backups: return Color(hex: 0x8C93AD)
        case .largeFiles: return Color(hex: 0xB89CF2)
        case .duplicates: return Color(hex: 0x74D1A6)
        }
    }
}

// MARK: - Icons

enum GlyphTint: String {
    case ink = ""
    case white = "-white"
    case green = "-green"
    case rose = "-rose"
    case muted = "-muted"
}

/// One icon from the app's own icon set.
struct Glyph: View {
    let name: String
    var size: CGFloat = 18
    var tint: GlyphTint = .ink

    var body: some View {
        Image("glyph-\(name)\(tint.rawValue)")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// An icon on a flat rounded tile.
struct IconTile: View {
    let glyph: String
    var color: Color = Theme.fog
    var size: CGFloat = 28
    var tint: GlyphTint = .ink
    var glyphScale: CGFloat = 0.6

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Glyph(name: glyph, size: size * glyphScale, tint: tint))
            .accessibilityHidden(true)
    }
}

/// The real icon of an app bundle, as Finder shows it.
struct AppIconView: View {
    let url: URL
    var size: CGFloat = 28

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A flat circular spinner in the theme's colours.
struct MistSpinner: View {
    var size: CGFloat = 44
    var lineWidth: CGFloat = 5
    var color: Color = Theme.ink

    @State private var isRotating = false

    var body: some View {
        ZStack {
            Circle().stroke(Theme.fog, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: 0.28)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(isRotating ? 360 : 0))
                .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: isRotating)
        }
        .frame(width: size, height: size)
        .onAppear { isRotating = true }
        .accessibilityLabel("Working")
    }
}

/// A thin flat progress bar.
struct FlatBar: View {
    let fraction: Double
    var color: Color = Theme.ink
    var track: Color = Theme.fog

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(color)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
    }
}

struct BrandMark: View {
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Theme.lilac)
            .frame(width: size, height: size)
            .overlay(Glyph(name: "swoosh", size: size * 0.66))
            .accessibilityHidden(true)
    }
}

// MARK: - Surfaces

struct CardBackground: ViewModifier {
    var radius: CGFloat = 20
    var fill: Color = Theme.card
    var stroke: Color = Theme.border

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(stroke))
    }
}

extension View {
    func card(radius: CGFloat = 20, fill: Color = Theme.card, stroke: Color = Theme.border) -> some View {
        modifier(CardBackground(radius: radius, fill: fill, stroke: stroke))
    }
}

struct HairlineDivider: View {
    var body: some View {
        Rectangle().fill(Theme.divider).frame(height: 1)
    }
}

// MARK: - Buttons

struct PillButtonStyle: ButtonStyle {
    enum Kind {
        case primary
        case secondary
        case danger
    }

    var kind: Kind = .secondary
    var large = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(large ? 14 : 13, .semibold))
            .foregroundStyle(kind == .secondary ? Theme.ink : Color.white)
            .lineLimit(1)
            .padding(.horizontal, large ? 22 : 16)
            .frame(height: large ? 44 : 34)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(kind == .secondary ? Theme.controlBorder : Color.clear))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
            .contentShape(Capsule())
    }

    private var background: Color {
        switch kind {
        case .primary: return Theme.ink
        case .danger: return Theme.rose
        case .secondary: return Color.white
        }
    }
}

/// A pill label with an icon from the icon set.
struct PillLabel: View {
    let title: String
    var glyph: String?
    var tint: GlyphTint = .ink
    var glyphSize: CGFloat = 15

    var body: some View {
        HStack(spacing: 7) {
            if let glyph {
                Glyph(name: glyph, size: glyphSize, tint: tint)
            }
            Text(title)
        }
    }
}

// MARK: - Controls

struct ConfidenceBadge: View {
    let confidence: Confidence

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(foreground).frame(width: 6, height: 6)
            Text(confidence.label)
        }
        .font(Theme.font(11, .bold))
        .foregroundStyle(foreground)
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(background, in: Capsule())
        .fixedSize()
    }

    private var foreground: Color {
        switch confidence {
        case .high: return Theme.green
        case .medium: return Theme.violet
        case .low: return Theme.rose
        }
    }

    private var background: Color {
        switch confidence {
        case .high: return Theme.mint
        case .medium: return Theme.violetBackground
        case .low: return Theme.roseBackground
        }
    }
}

struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.08))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.12))
        return path
    }
}

struct CheckboxBox: View {
    enum Mark {
        case on
        case off
        case mixed
    }

    let mark: Mark
    var muted = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(mark == .off ? Color.white : (muted ? Theme.checkboxMuted : Theme.ink))
            if mark == .off {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Theme.checkboxBorder, lineWidth: 1.5)
            }
            if mark == .on {
                CheckShape()
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(width: 10, height: 9)
            }
            if mark == .mixed {
                Capsule().fill(Color.white).frame(width: 9, height: 2)
            }
        }
        .frame(width: 18, height: 18)
    }
}

struct MistCheckboxStyle: ToggleStyle {
    var muted = false

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 10) {
                CheckboxBox(mark: configuration.isOn ? .on : .off, muted: muted)
                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

struct SearchPill: View {
    let prompt: String
    @Binding var text: String
    var width: CGFloat = 220

    var body: some View {
        HStack(spacing: 8) {
            Glyph(name: "search", size: 15, tint: .muted)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.font(13))
        }
        .padding(.horizontal, 14)
        .frame(width: width, height: 34)
        .background(Color.white, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.controlBorder))
    }
}

struct SectionLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(Theme.font(11, .bold))
            .tracking(0.6)
            .foregroundStyle(Theme.inkSecondary)
    }
}

struct PageHeader<Actions: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.font(26, .heavy))
                    .foregroundStyle(Theme.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.font(13))
                        .foregroundStyle(Theme.inkSecondary)
                }
            }
            Spacer(minLength: 12)
            actions
        }
        .padding(.top, 22)
        .padding(.bottom, 18)
    }
}

/// A rounded chip with an icon, used for status such as Full Disk Access.
struct StatusChip: View {
    let text: String
    let glyph: String
    let tint: GlyphTint
    let foreground: Color
    let background: Color

    var body: some View {
        HStack(spacing: 8) {
            Glyph(name: glyph, size: 18, tint: tint)
            Text(text)
                .font(Theme.font(12, .semibold))
                .foregroundStyle(foreground)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
