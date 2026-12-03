import SwiftUI
import ZonepadCore

/// spec §24.3: a recorded chord or key drawn as keycaps; while recording, a glowing capsule that asks for the keys.
/// The recording itself is the model's (`SettingsModel.handle`): focus the field, space, then the chord; esc cancels,
/// delete clears.
struct KeyRecorderField: View {
    enum Content: Equatable {
        case chord(String)
        case keys([String])
    }

    let content: Content
    /// nil = not recording; otherwise the keys recorded so far (a key list takes several).
    let recording: [String]?
    let prompt: String
    var labels: [String] = []

    var body: some View {
        if let recording {
            HStack(spacing: 6) {
                ForEach(Array(recording.enumerated()), id: \.offset) { _, k in Keycap(text: Self.symbol(k)) }
                Text(prompt)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
            .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5))
        } else {
            switch content {
            case .chord(let text):
                if text.isEmpty {
                    OffLabel()
                } else {
                    HStack(spacing: 3) { ForEach(Self.parts(text), id: \.self) { Keycap(text: $0) } }
                }
            case .keys(let keys):
                HStack(spacing: 8) {
                    ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
                        VStack(spacing: 2) {
                            if k.isEmpty { OffLabel() } else { Keycap(text: Self.symbol(k)) }
                            if labels.indices.contains(i) {
                                Text(labels[i]).font(.system(size: 9)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    /// `alt+shift+tab` → `⌥ ⇧ ⇥`: modifiers first (in macOS order), then the key.
    static func parts(_ chord: String) -> [String] {
        let tokens = chord.split(separator: "+").map(String.init)
        guard let key = tokens.last else { return [] }
        let mods = Set(tokens.dropLast())
        var out: [String] = []
        if mods.contains("ctrl") { out.append("⌃") }
        if mods.contains("alt") { out.append("⌥") }
        if mods.contains("shift") { out.append("⇧") }
        if mods.contains("cmd") { out.append("⌘") }
        return out + [symbol(key)]
    }

    static func symbol(_ key: String) -> String {
        switch key {
        case "tab": return "⇥"
        case "space": return "space"
        case "return": return "↩"
        case "delete": return "⌫"
        case "escape": return "esc"
        case "left": return "←"
        case "right": return "→"
        case "up": return "↑"
        case "down": return "↓"
        case "`": return "`"
        default: return key.count == 1 ? key.uppercased() : key
        }
    }
}

/// One key, macOS keycap style: a rounded cap with a hairline border and a soft bottom edge.
struct Keycap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .lineLimit(1)
            .fixedSize()  // a key name never wraps (`space` was drawn as spa / ce)
            .frame(minWidth: 22, minHeight: 22)
            .padding(.horizontal, text.count > 1 ? 6 : 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.18), radius: 0, x: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5)
            )
    }
}

struct OffLabel: View {
    var body: some View {
        Text(SettingsText.off)
            .font(.system(size: 12))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
    }
}
