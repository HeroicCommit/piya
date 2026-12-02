import SwiftUI

/// Structured decision card rendered from ```decision or ```choice fenced JSON blocks.
/// Used both for decision-making games (with optional stats/turns) and everyday task choices.
struct DecisionCard: Equatable {
    let title: String
    let subtitle: String?
    let stats: [DecisionStat]
    let choices: [DecisionChoice]

    struct DecisionStat: Identifiable, Equatable {
        let id: String
        let label: String
        let displayValue: String
        let numericValue: Double?
        let maxValue: Double?
        let delta: Double?
        let deltaText: String?

        var progress: Double? {
            guard let v = numericValue, let m = maxValue, m > 0 else { return nil }
            return min(max(v / m, 0), 1)
        }
    }

    struct DecisionChoice: Identifiable, Equatable {
        let id: String
        let badge: String
        let label: String
        let hint: String?
        let replyText: String

        func matchesReply(_ reply: String?) -> Bool {
            guard let raw = reply?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return false
            }
            let lower = raw.lowercased()
            return lower == replyText.lowercased()
                || lower == label.lowercased()
                || lower == "\(badge): \(label)".lowercased()
                || lower == "\(badge). \(label)".lowercased()
                || lower == badge.lowercased()
        }
    }

    /// Forgiving JSON parser so minor LLM key variations still render cleanly.
    static func parse(_ raw: String) -> DecisionCard? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let rawChoices = (obj["choices"] as? [Any]) ?? (obj["options"] as? [Any]) ?? []
        var choices: [DecisionChoice] = []
        for (index, item) in rawChoices.enumerated() {
            let fallbackBadge = "\(index + 1)"
            if let str = item as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                choices.append(DecisionChoice(
                    id: "\(index):\(trimmed)",
                    badge: fallbackBadge,
                    label: trimmed,
                    hint: nil,
                    replyText: trimmed
                ))
            } else if let dict = item as? [String: Any] {
                let label = (dict["label"] as? String ?? dict["text"] as? String ?? dict["title"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty else { continue }
                let badge = (dict["id"] as? String ?? (dict["id"] as? Int).map(String.init) ?? fallbackBadge)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let finalBadge = badge.isEmpty ? fallbackBadge : badge
                let hint = (dict["hint"] as? String ?? dict["description"] as? String ?? dict["detail"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanHint = (hint?.isEmpty == false) ? hint : nil
                let customReply = (dict["value"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let replyText = (customReply?.isEmpty == false) ? customReply! : "\(finalBadge): \(label)"
                choices.append(DecisionChoice(
                    id: "\(index):\(finalBadge):\(label)",
                    badge: finalBadge,
                    label: label,
                    hint: cleanHint,
                    replyText: replyText
                ))
            }
        }
        guard !choices.isEmpty else { return nil }

        let title = (obj["title"] as? String ?? obj["prompt"] as? String ?? obj["question"] as? String ?? "Decision")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = title.isEmpty ? "Decision" : title

        var subtitle = (obj["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if subtitle == nil || subtitle?.isEmpty == true {
            if let turn = obj["turn"] as? Int {
                subtitle = "Turn \(turn)"
            } else if let turnStr = obj["turn"] as? String, !turnStr.isEmpty {
                subtitle = turnStr
            }
        }

        var stats: [DecisionStat] = []
        if let rawStats = obj["stats"] as? [[String: Any]] {
            for (index, dict) in rawStats.enumerated() {
                let label = (dict["label"] as? String ?? dict["name"] as? String ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty else { continue }

                let numericValue: Double? = Self.asDouble(dict["value"])
                let maxValue: Double? = Self.asDouble(dict["max"])
                let displayValue: String
                if let strVal = dict["value"] as? String, !strVal.isEmpty {
                    displayValue = strVal
                } else if let num = numericValue {
                    if let m = maxValue, m == 100 {
                        displayValue = "\(Self.formatNumber(num))%"
                    } else if let m = maxValue {
                        displayValue = "\(Self.formatNumber(num))/\(Self.formatNumber(m))"
                    } else {
                        displayValue = Self.formatNumber(num)
                    }
                } else {
                    continue
                }

                let delta = Self.asDouble(dict["delta"])
                let deltaText: String?
                if let strDelta = dict["delta"] as? String, !strDelta.isEmpty {
                    deltaText = strDelta
                } else if let d = delta, d != 0 {
                    deltaText = (d > 0 ? "+" : "") + Self.formatNumber(d)
                } else {
                    deltaText = nil
                }

                stats.append(DecisionStat(
                    id: "\(index):\(label)",
                    label: label,
                    displayValue: displayValue,
                    numericValue: numericValue,
                    maxValue: maxValue,
                    delta: delta,
                    deltaText: deltaText
                ))
            }
        }

        return DecisionCard(
            title: finalTitle,
            subtitle: (subtitle?.isEmpty == false) ? subtitle : nil,
            stats: stats,
            choices: choices
        )
    }

    private static func asDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(format: "%.1f", value)
    }
}

struct DecisionCardView: View {
    let card: DecisionCard
    let isInteractive: Bool
    let selectedReply: String?
    let onSelect: ((String) -> Void)?

    @AppStorage(ChatAppearance.sizeKey) private var fontSize: Double = ChatAppearance.defaultSize
    @AppStorage(ChatAppearance.styleKey) private var fontStyle: String = ChatFontStyle.system.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if !card.stats.isEmpty {
                statsGrid
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(card.choices) { choice in
                    DecisionChoiceButton(
                        choice: choice,
                        fontSize: fontSize,
                        fontStyle: fontStyle,
                        isInteractive: isInteractive && onSelect != nil,
                        isSelected: choice.matchesReply(selectedReply),
                        hasOtherSelection: selectedReply != nil && !choice.matchesReply(selectedReply)
                    ) {
                        onSelect?(choice.replyText)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        )
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: card.stats.isEmpty ? "signpost.right.and.left" : "gamecontroller")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Text(card.title)
                .font(ChatAppearance.font(size: fontSize, style: fontStyle).weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 8)
            if let subtitle = card.subtitle {
                Text(subtitle)
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07))
                    .clipShape(Capsule())
            }
        }
    }

    private var statsGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 115), spacing: 8)],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(card.stats) { stat in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(stat.label)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(stat.displayValue)
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                        if let deltaText = stat.deltaText {
                            Text(deltaText)
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(deltaColor(for: stat.delta))
                        }
                    }
                    if let progress = stat.progress {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.10))
                                Capsule()
                                    .fill(barColor(for: progress))
                                    .frame(width: max(4, geo.size.width * progress))
                            }
                        }
                        .frame(height: 4)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func deltaColor(for delta: Double?) -> Color {
        guard let d = delta else { return .secondary }
        if d > 0 { return .green }
        if d < 0 { return .red }
        return .secondary
    }

    private func barColor(for progress: Double) -> Color {
        if progress <= 0.25 { return .red }
        if progress <= 0.50 { return .orange }
        return .accentColor
    }
}

private struct DecisionChoiceButton: View {
    let choice: DecisionCard.DecisionChoice
    let fontSize: Double
    let fontStyle: String
    let isInteractive: Bool
    let isSelected: Bool
    let hasOtherSelection: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                Text(choice.badge)
                    .font(.caption2.weight(.bold).monospaced())
                    .foregroundStyle(isSelected ? .white : (hovering && isInteractive ? Color.accentColor : .secondary))
                    .frame(minWidth: 22, minHeight: 22)
                    .padding(.horizontal, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? Color.accentColor : Color.primary.opacity(hovering && isInteractive ? 0.10 : 0.07))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.label)
                        .font(ChatAppearance.font(size: fontSize, style: fontStyle).weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if let hint = choice.hint {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 6)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.accentColor)
                } else if isInteractive {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(hovering ? Color.accentColor : .secondary.opacity(0.6))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(backgroundFill)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(borderColor, lineWidth: isSelected ? 1.2 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!isInteractive)
        .opacity(hasOtherSelection ? 0.55 : 1.0)
        .onHover { hovering = $0 }
    }

    private var backgroundFill: Color {
        if isSelected { return Color.accentColor.opacity(0.14) }
        if hovering && isInteractive { return Color.accentColor.opacity(0.10) }
        return Color.primary.opacity(0.03)
    }

    private var borderColor: Color {
        if isSelected { return Color.accentColor.opacity(0.55) }
        if hovering && isInteractive { return Color.accentColor.opacity(0.35) }
        return Color.primary.opacity(0.08)
    }
}
