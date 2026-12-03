import SwiftUI
import ZonepadCore

/// spec §24.4 Monitors tab: the monitors as they are arranged, numbered in zonepad's order, and the order list —
/// ↑ ↓ (w s) select, ⌥↑↓ move (saved to `layouts.toml` at once), x back to automatic.
struct MonitorsOrderView: View {
    @ObservedObject var model: SettingsModel
    let focused: Bool

    var body: some View {
        let ordered = model.orderedDisplays
        VStack(alignment: .leading, spacing: 10) {
            Arrangement(displays: ordered, selected: focused ? model.orderIndex : nil)
                .frame(height: 120)
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { i, d in
                    HStack(spacing: 10) {
                        Text("\(i + 1)").font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit()).frame(width: 18)
                        Text(d.name ?? d.id).font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        Text(String(d.id.prefix(8))).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
                        if focused && model.orderIndex == i && !model.orderLocked {
                            Image(systemName: "arrow.up.arrow.down").font(.system(size: 10)).foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(focused && model.orderIndex == i ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.04)))
                }
            }
            .opacity(model.orderLocked ? 0.5 : 1)
        }
    }
}

/// The displays' frames scaled into the view, each with its number.
struct Arrangement: View {
    let displays: [DisplayInfo]
    let selected: Int?

    var body: some View {
        GeometryReader { geo in
            let frames = Self.frames(displays, in: geo.size)
            ForEach(Array(frames.enumerated()), id: \.offset) { i, f in
                tile(i, f)
            }
        }
    }

    private func tile(_ i: Int, _ f: CGRect) -> some View {
        let isSelected = i == selected
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        // §25.9 ZP-102: colours and sizes first, so the view chain type-checks in time
        let fill: Color = isSelected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08)
        let stroke: Color = isSelected ? Color.accentColor : Color.primary.opacity(0.2)
        let lineWidth: CGFloat = isSelected ? 2 : 1
        let fontSize: CGFloat = min(34, f.height * 0.5)
        return shape
            .fill(fill)
            .overlay(shape.strokeBorder(stroke, lineWidth: lineWidth))
            .overlay(Text("\(i + 1)").font(.system(size: fontSize, weight: .bold, design: .rounded)))
            .frame(width: f.width, height: f.height)
            .position(x: f.midX, y: f.midY)
    }

    /// AX frames (y down) fitted into `size`, centred, 2 pt apart.
    static func frames(_ displays: [DisplayInfo], in size: CGSize) -> [CGRect] {
        guard !displays.isEmpty else { return [] }
        let minX = displays.map(\.frame.x).min()!, minY = displays.map(\.frame.y).min()!
        let maxX = displays.map { $0.frame.x + $0.frame.width }.max()!
        let maxY = displays.map { $0.frame.y + $0.frame.height }.max()!
        let w = max(1, maxX - minX), h = max(1, maxY - minY)
        let scale = min(Double(size.width) / w, Double(size.height) / h)
        let offX = (Double(size.width) - w * scale) / 2, offY = (Double(size.height) - h * scale) / 2
        return displays.map { d in
            CGRect(x: offX + (d.frame.x - minX) * scale + 2, y: offY + (d.frame.y - minY) * scale + 2,
                   width: max(0, d.frame.width * scale - 4), height: max(0, d.frame.height * scale - 4))
        }
    }
}
