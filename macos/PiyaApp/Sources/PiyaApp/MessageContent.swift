import AppKit
import SwiftUI

/// One segment of a chat message.
enum MessageSegment: Identifiable, Equatable {
    case text(String)
    case code(language: String?, code: String)
    /// ```mermaid block → rendered diagram.
    case mermaid(String)
    /// Display equation (`$$…$$`, `\[…\]`, ```math/```latex).
    case math(String)
    /// Prose containing inline `\(…\)` math, rendered with KaTeX.
    case inlineMath(String)
    /// ```decision / ```choice JSON block → native interactive Decision Card.
    case decision(DecisionCard)

    var id: String {
        switch self {
        case .text(let s):
            // Prefer length + prefix — hashing full huge strings is expensive.
            let n = s.utf16.count
            let head = s.prefix(48)
            return "t:\(n):\(head)"
        case .code(let lang, let code):
            let n = code.utf16.count
            return "c:\(lang ?? ""):\(n):\(code.prefix(32))"
        case .mermaid(let src):
            return "m:\(src.utf16.count):\(src.prefix(32))"
        case .math(let src):
            return "x:\(src.utf16.count):\(src.prefix(32))"
        case .inlineMath(let src):
            return "i:\(src.utf16.count):\(src.prefix(32))"
        case .decision(let card):
            return "d:\(card.title):\(card.subtitle ?? ""):\(card.choices.map(\.label).joined(separator: "|"))"
        }
    }
}

enum MessageMarkdown {
    /// Above this, skip markdown + linkify.
    static let richParseLimit = 4_000
    /// Above this, collapse the bubble until the user expands it.
    static let collapseLimit = 2_000
    /// Composer switches to a compact paste chip above this size.
    static let composerCompactLimit = 1_200

    /// O(1) length for ASCII-heavy dumps (avoids walking Character view).
    static func length(_ text: String) -> Int { text.utf16.count }

    static func isLarge(_ text: String) -> Bool { length(text) > collapseLimit }

    /// Split markdown into prose and ``` fenced ``` code blocks.
    static func segments(from text: String) -> [MessageSegment] {
        if length(text) > richParseLimit * 2 {
            return [.text(text)]
        }

        var segments: [MessageSegment] = []
        var remaining = text[...]

        while let fenceStart = remaining.range(of: "```") {
            let before = String(remaining[..<fenceStart.lowerBound])
            if !before.isEmpty {
                segments.append(contentsOf: splitMath(before))
            }

            remaining = remaining[fenceStart.upperBound...]
            let language: String?
            let bodyStart: String.SubSequence

            if let newline = remaining.firstIndex(of: "\n") {
                let langLine = remaining[..<newline].trimmingCharacters(in: .whitespacesAndNewlines)
                language = langLine.isEmpty ? nil : String(langLine)
                bodyStart = remaining[remaining.index(after: newline)...]
            } else {
                language = nil
                bodyStart = remaining
                segments.append(.code(language: language, code: String(bodyStart)))
                return segments
            }

            if let fenceEnd = bodyStart.range(of: "```") {
                var code = String(bodyStart[..<fenceEnd.lowerBound])
                if code.hasSuffix("\n") {
                    code.removeLast()
                }
                segments.append(fencedSegment(language: language, code: code))
                remaining = bodyStart[fenceEnd.upperBound...]
                if remaining.first == "\n" {
                    remaining = remaining.dropFirst()
                }
            } else {
                segments.append(.code(language: language, code: String(bodyStart)))
                return segments
            }
        }

        let rest = String(remaining)
        if !rest.isEmpty {
            segments.append(contentsOf: splitMath(rest))
        }
        if segments.isEmpty {
            segments.append(.text(text))
        }
        return segments
    }

    private static let mathLanguages: Set<String> = ["math", "latex", "tex", "katex"]
    private static let decisionLanguages: Set<String> = ["decision", "choice"]

    /// Complete fenced blocks: Mermaid, math, and decision cards get rendered; everything else stays code.
    private static func fencedSegment(language: String?, code: String) -> MessageSegment {
        let lang = language?.lowercased() ?? ""
        let body = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if lang == "mermaid", !body.isEmpty { return .mermaid(body) }
        if mathLanguages.contains(lang), !body.isEmpty { return .math(body) }
        if decisionLanguages.contains(lang), !body.isEmpty, let card = DecisionCard.parse(body) {
            return .decision(card)
        }
        return .code(language: language, code: code)
    }

    /// Pulls display equations (`$$…$$`, `\[…\]`) out of prose. Single `$` is never treated as
    /// math so prices like "$5 and $10" stay text.
    static func splitMath(_ text: String) -> [MessageSegment] {
        var out: [MessageSegment] = []
        var rest = text[...]
        while true {
            let opener: (range: Range<Substring.Index>, close: String)? = {
                let dollars = rest.range(of: "$$")
                let bracket = rest.range(of: "\\[")
                switch (dollars, bracket) {
                case let (d?, b?): return d.lowerBound <= b.lowerBound ? (d, "$$") : (b, "\\]")
                case let (d?, nil): return (d, "$$")
                case let (nil, b?): return (b, "\\]")
                default: return nil
                }
            }()
            guard let opener,
                  let close = rest[opener.range.upperBound...].range(of: opener.close)
            else { break }
            let inner = rest[opener.range.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !inner.isEmpty, inner.utf16.count < 4_000 else { break }
            appendProse(String(rest[..<opener.range.lowerBound]), to: &out)
            out.append(.math(inner))
            rest = rest[close.upperBound...]
        }
        appendProse(String(rest), to: &out)
        return out
    }

    private static func appendProse(_ text: String, to out: inout [MessageSegment]) {
        guard !text.isEmpty else { return }
        if text.contains("\\("), text.contains("\\)") {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { out.append(.inlineMath(trimmed)) }
        } else {
            out.append(.text(text))
        }
    }

    static func attributedProse(_ text: String) -> AttributedString {
        if length(text) > richParseLimit {
            return AttributedString(text)
        }

        var result: AttributedString
        if let markdown = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            result = markdown
        } else {
            result = parseBoldMarkdown(text)
        }
        linkifyBareURLs(in: &result)
        return result
    }

    private static func parseBoldMarkdown(_ text: String) -> AttributedString {
        var result = AttributedString()
        var remaining = text[...]
        var safety = 0
        while let start = remaining.range(of: "**"), safety < 200 {
            safety += 1
            result.append(AttributedString(remaining[..<start.lowerBound]))
            remaining = remaining[start.upperBound...]
            if let end = remaining.range(of: "**") {
                var bold = AttributedString(remaining[..<end.lowerBound])
                bold.inlinePresentationIntent = .stronglyEmphasized
                result.append(bold)
                remaining = remaining[end.upperBound...]
            } else {
                result.append(AttributedString("**"))
                result.append(AttributedString(remaining))
                return result
            }
        }
        result.append(AttributedString(remaining))
        return result
    }

    private static func linkifyBareURLs(in text: inout AttributedString) {
        let plain = String(text.characters)
        if plain.utf16.count > richParseLimit { return }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return
        }
        let nsRange = NSRange(plain.startIndex..<plain.endIndex, in: plain)
        var links = 0
        detector.enumerateMatches(in: plain, options: [], range: nsRange) { match, _, stop in
            guard links < 40 else {
                stop.pointee = true
                return
            }
            guard let match, let url = match.url,
                  let range = Range(match.range, in: plain),
                  let attrRange = Range(range, in: text) else { return }
            if text[attrRange].link != nil { return }
            text[attrRange].link = url
            text[attrRange].foregroundColor = NSColor.linkColor
            text[attrRange].underlineStyle = .single
            links += 1
        }
    }

    /// Build a short preview without `split`ting the entire dump (that alone can peg CPU).
    static func preview(_ text: String, maxChars: Int = 800, maxLines: Int = 16) -> String {
        var out = String()
        out.reserveCapacity(min(maxChars + 4, 1_024))
        var lines = 0
        var chars = 0
        for ch in text {
            if ch == "\n" {
                lines += 1
                if lines >= maxLines { break }
            }
            out.append(ch)
            chars += 1
            if chars >= maxChars { break }
        }
        if chars < length(text) {
            out.append("…")
        }
        return out
    }

    static func sizeLabel(_ text: String) -> String {
        let n = length(text)
        if n >= 1_000 {
            return String(format: "%.1fK chars", Double(n) / 1_000.0)
        }
        return "\(n) chars"
    }
}

struct MessageBubbleContent: View {
    let text: String
    var attachments: [AttachmentItem] = []
    let isUser: Bool
    var canSelectDecision: Bool = false
    var nextUserReply: String? = nil
    var onSelectChoice: ((String) -> Void)? = nil
    @State private var expanded = false
    @AppStorage(ChatAppearance.sizeKey) private var fontSize: Double = ChatAppearance.defaultSize
    @AppStorage(ChatAppearance.styleKey) private var fontStyle: String = ChatFontStyle.system.rawValue

    /// Long game/story turns must still render their Decision Card, so assistant
    /// messages with a decision block skip the large-paste collapse (up to the rich-parse cap).
    private var hasDecisionBlock: Bool {
        !isUser
            && MessageMarkdown.length(text) <= MessageMarkdown.richParseLimit * 2
            && (text.contains("```decision") || text.contains("```choice"))
    }

    private var large: Bool { MessageMarkdown.isLarge(text) && !hasDecisionBlock }
    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !attachments.isEmpty {
                attachmentsView
            }
            if hasText {
                if large && !expanded {
                    largeCollapsedBody
                } else if large && expanded {
                    largeExpandedBody
                } else {
                    smallRichBody
                }
            }
        }
        .padding(.horizontal, large ? 10 : 12)
        .padding(.vertical, large ? 10 : 9)
        .background(isUser ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var attachmentsView: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(attachments) { att in
                if att.isImage, let nsImg = NSImage(contentsOfFile: att.resolvedPath) {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: att.resolvedPath))
                    } label: {
                        Image(nsImage: nsImg)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 260, maxHeight: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Open \(att.name)")
                } else {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: att.resolvedPath))
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: att.symbolName)
                                    .font(.caption.weight(.semibold))
                                Text(att.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text("· \(att.badgeLabel)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if att.kind == "audio", !att.text.isEmpty, !hasText {
                                Text("“\(MessageMarkdown.preview(att.text, maxChars: 240, maxLines: 4))”")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Open \(att.name)")
                }
            }
        }
    }

    private var largeCollapsedBody: some View {
        // Capture preview once — never touch full-string markdown paths.
        let snippet = MessageMarkdown.preview(text)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "doc.plaintext")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Large paste · \(MessageMarkdown.sizeLabel(text))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            Text(snippet)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.85))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(16)
            Button("Show all") { expanded = true }
                .font(.caption.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
    }

    private var largeExpandedBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(MessageMarkdown.sizeLabel(text))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Show less") { expanded = false }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            LargePlainTextView(text: text)
                .frame(minHeight: 180, maxHeight: 360)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var smallRichBody: some View {
        let segments = MessageMarkdown.segments(from: text)
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(segments) { segment in
                switch segment {
                case .text(let prose):
                    if !prose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(MessageMarkdown.attributedProse(prose))
                            .font(ChatAppearance.font(size: fontSize, style: fontStyle))
                            .tint(.accentColor)
                            .environment(\.openURL, OpenURLAction { url in
                                NSWorkspace.shared.open(url)
                                return .handled
                            })
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .code(let language, let code):
                    CodeBlockView(language: language, code: code)
                case .mermaid(let source):
                    RichWebBlock(kind: .mermaid, source: source)
                case .math(let source):
                    RichWebBlock(kind: .math, source: source)
                case .inlineMath(let source):
                    RichWebBlock(kind: .prose, source: source)
                case .decision(let card):
                    DecisionCardView(
                        card: card,
                        isInteractive: canSelectDecision,
                        selectedReply: nextUserReply,
                        onSelect: onSelectChoice
                    )
                }
            }
        }
    }
}

struct CodeBlockView: View {
    let language: String?
    let code: String
    @AppStorage(ChatAppearance.sizeKey) private var fontSize: Double = ChatAppearance.defaultSize
    @State private var copied = false
    @State private var expanded = false

    private var isHuge: Bool { MessageMarkdown.isLarge(code) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(languageLabel)
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(.secondary)
                    .textCase(.lowercase)
                Spacer(minLength: 8)
                if isHuge {
                    Button(expanded ? "Less" : "More") { expanded.toggle() }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                Button(action: copyCode) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(copied ? "Copied" : "Copy code")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.06))

            if isHuge && expanded {
                LargePlainTextView(text: code)
                    .frame(minHeight: 120, maxHeight: 320)
            } else {
                Text(isHuge ? MessageMarkdown.preview(code, maxChars: 1_000, maxLines: 20) : code)
                    .font(ChatAppearance.codeFont(size: fontSize))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(isHuge ? 20 : nil)
            }
        }
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var languageLabel: String {
        if let language, !language.isEmpty { return language }
        return "code"
    }

    private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
