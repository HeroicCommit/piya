import AppKit
import SwiftUI

/// Chat text appearance (Settings → General → Appearance). Stored in UserDefaults so
/// views can read it with `@AppStorage(ChatAppearance.sizeKey)` and update live.
enum ChatFontStyle: String, CaseIterable, Identifiable {
    case system, rounded, serif, monospaced

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .rounded: return "Rounded"
        case .serif: return "Serif"
        case .monospaced: return "Monospaced"
        }
    }

    var design: Font.Design {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }

    var nsDesign: NSFontDescriptor.SystemDesign {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }

    /// CSS font stack for web-rendered blocks (equations' surrounding text, diagram labels).
    var cssFamily: String {
        switch self {
        case .system: return "-apple-system, system-ui, sans-serif"
        case .rounded: return "ui-rounded, -apple-system, system-ui, sans-serif"
        case .serif: return "ui-serif, 'New York', Georgia, serif"
        case .monospaced: return "ui-monospace, 'SF Mono', Menlo, monospace"
        }
    }
}

enum ChatAppearance {
    static let sizeKey = "PiyaChatFontSize"
    static let styleKey = "PiyaChatFontStyle"
    static let defaultSize: Double = 13
    static let sizeRange: ClosedRange<Double> = 11...22

    static func style(_ raw: String) -> ChatFontStyle { ChatFontStyle(rawValue: raw) ?? .system }

    static func clamped(_ size: Double) -> CGFloat {
        CGFloat(min(max(size, sizeRange.lowerBound), sizeRange.upperBound))
    }

    /// Message prose font.
    static func font(size: Double, style raw: String) -> Font {
        .system(size: clamped(size), design: style(raw).design)
    }

    /// Code is always monospaced, one point smaller than prose (matches the old body/callout pair).
    static func codeFont(size: Double) -> Font {
        .system(size: clamped(size) - 1, design: .monospaced)
    }

    /// AppKit font for the composer field.
    static func nsFont(size: Double, style raw: String) -> NSFont {
        let base = NSFont.systemFont(ofSize: clamped(size))
        guard let descriptor = base.fontDescriptor.withDesign(style(raw).nsDesign) else { return base }
        return NSFont(descriptor: descriptor, size: clamped(size)) ?? base
    }
}

/// Settings rows: font style picker, size slider, live preview, reset.
struct ChatAppearanceSettings: View {
    @AppStorage(ChatAppearance.sizeKey) private var fontSize: Double = ChatAppearance.defaultSize
    @AppStorage(ChatAppearance.styleKey) private var fontStyle: String = ChatFontStyle.system.rawValue

    var body: some View {
        Picker("Chat font", selection: $fontStyle) {
            ForEach(ChatFontStyle.allCases) { style in
                Text(style.label).tag(style.rawValue)
            }
        }
        LabeledContent("Text size") {
            HStack(spacing: 10) {
                Button { fontSize = max(ChatAppearance.sizeRange.lowerBound, fontSize - 1) } label: {
                    Image(systemName: "textformat.size.smaller")
                }
                .buttonStyle(.borderless)
                .help("Smaller")
                Slider(value: $fontSize, in: ChatAppearance.sizeRange, step: 1)
                    .frame(width: 160)
                Button { fontSize = min(ChatAppearance.sizeRange.upperBound, fontSize + 1) } label: {
                    Image(systemName: "textformat.size.larger")
                }
                .buttonStyle(.borderless)
                .help("Larger")
                Text("\(Int(fontSize)) pt")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text("The quick brown fox jumps over the lazy dog.")
                .font(ChatAppearance.font(size: fontSize, style: fontStyle))
            Text("let answer = 42")
                .font(ChatAppearance.codeFont(size: fontSize))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        if fontSize != ChatAppearance.defaultSize || fontStyle != ChatFontStyle.system.rawValue {
            Button("Reset to default") {
                fontSize = ChatAppearance.defaultSize
                fontStyle = ChatFontStyle.system.rawValue
            }
        }
    }
}
