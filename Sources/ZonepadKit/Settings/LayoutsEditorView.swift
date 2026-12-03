import SwiftUI
import ZonepadCore

/// spec §24.4: the Layouts tab's splits — the twelve slots as the preset card lays them out (`1 2 3 / q w e / a s d /
/// z x c`), and the split editor inside the window on the overlay editor's own Core rules (`SplitEditor`): the same
/// keys, the same stages, the same `layouts.toml`.
struct LayoutsEditorView: View {
    @ObservedObject var model: SettingsModel
    let focused: Bool

    var body: some View {
        if case .splitEditor(let key, let editor) = model.interaction {
            SplitEditorPanel(slot: key, editor: editor)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(Array(SettingsModel.slotGrid.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(row, id: \.self) { key in
                                SlotTile(key: key, grid: model.presets[key], inConfig: model.slotInConfig(key),
                                         selected: focused && model.slot == key,
                                         editingName: model.interaction == .editingText(.slotName(key)) ? model : nil)
                                    .onTapGesture { model.focus(.field("presets.*")); model.selectSlot(key) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One slot: its key, a picture of its zones, its name.
struct SlotTile: View {
    let key: PresetKey
    let grid: PresetGrid?
    let inConfig: Bool
    let selected: Bool
    /// Set while the name is typed (`r`).
    let editingName: SettingsModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Keycap(text: KeyRecorderField.symbol(key.rawValue))
                if let editingName {
                    TextEntry(model: editingName, width: 110)
                } else {
                    Text(grid?.name ?? SettingsText.emptySlot)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(grid == nil ? .tertiary : .secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if inConfig {
                    Label(SettingsText.inConfigFile, systemImage: "lock.fill")
                        .labelStyle(.iconOnly).font(.system(size: 10)).foregroundStyle(.orange)
                        .help(SettingsText.inConfigFile)
                }
            }
            ZStack {
                if let grid {
                    GridPicture(grid: grid, highlight: nil, gap: 2.5)
                } else {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .frame(height: 58)
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(selected ? 0.0 : 0.035)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
    }
}

/// A split drawn small: every zone a rounded tile with its key letter.
struct GridPicture: View {
    let grid: PresetGrid
    let highlight: Int?
    var gap: Double = 3

    var body: some View {
        GeometryReader { geo in
            let usable = Rect(x: 0, y: 0, width: geo.size.width, height: geo.size.height)
            ForEach(grid.zones, id: \.self) { z in
                if let cells = grid.cells(of: z) {
                    // §25.9 ZP-102: the numbers are worked out first so the view chain type-checks in time
                    let f = LayoutEngine.frame(for: cells, in: grid, usable: usable, gap: gap)
                    let fill: Color = ZoneColors.color(z).opacity(z == highlight ? 0.9 : 0.55)
                    let fontSize: CGFloat = min(14, max(9, CGFloat(f.height) * 0.32))
                    let width: CGFloat = max(0, CGFloat(f.width))
                    let height: CGFloat = max(0, CGFloat(f.height))
                    let centre = CGPoint(x: CGFloat(f.x + f.width / 2), y: CGFloat(f.y + f.height / 2))
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(fill)
                        .overlay(Text(String(grid.label(for: z)))
                            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white))
                        .frame(width: width, height: height)
                        .position(centre)
                }
            }
        }
    }
}

enum ZoneColors {
    /// Calm, distinct hues for zones 1–9.
    static func color(_ zone: Int) -> Color {
        let hues: [Double] = [0.58, 0.47, 0.75, 0.08, 0.33, 0.9, 0.52, 0.14, 0.68]
        return Color(hue: hues[(zone - 1 + hues.count) % hues.count], saturation: 0.55, brightness: 0.78)
    }
}

/// The split editor in the window: stage chips, the grid at 16:10 with weights, cursor, selection and problems.
struct SplitEditorPanel: View {
    let slot: PresetKey
    let editor: SplitEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(SettingsText.splitEditorTitle(slot, name: editor.name)).font(.system(size: 12, weight: .semibold))
                Spacer()
                HStack(spacing: 4) {
                    ForEach([SplitEditorStage.size, .paint, .weights], id: \.self) { s in
                        Text(SettingsText.splitStageTitle(s))
                            .font(.system(size: 11, weight: s == editor.stage ? .semibold : .regular))
                            .foregroundStyle(s == editor.stage ? Color.white : Color.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(s == editor.stage ? Color.accentColor : Color.primary.opacity(0.07)))
                        if s != .weights { Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(.tertiary) }
                    }
                }
            }
            EditorGrid(editor: editor)
                .frame(maxWidth: .infinity)
                .frame(height: 280)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }
}

struct EditorGrid: View {
    let editor: SplitEditor

    /// A zone drawn as one tile when its cells fill a rectangle, else cell by cell (red, §16.17 problems).
    struct Tile: Hashable { var zone: Int?; var col: Int; var row: Int; var width: Int; var height: Int; var problem: Bool }

    static func tiles(_ e: SplitEditor) -> [Tile] {
        var cells: [Int: [GridCell]] = [:]
        var out: [Tile] = []
        for r in 0..<e.rowCount {
            for c in 0..<e.columnCount {
                if let z = e.grid[r][c] { cells[z, default: []].append(GridCell(col: c, row: r)) }
                else { out.append(Tile(zone: nil, col: c, row: r, width: 1, height: 1, problem: false)) }
            }
        }
        let problems = e.nonRectangularCells
        for (z, list) in cells.sorted(by: { $0.key < $1.key }) {
            if list.contains(where: problems.contains) {
                out += list.map { Tile(zone: z, col: $0.col, row: $0.row, width: 1, height: 1, problem: true) }
            } else {
                let c0 = list.map(\.col).min()!, r0 = list.map(\.row).min()!
                out.append(Tile(zone: z, col: c0, row: r0, width: list.map(\.col).max()! - c0 + 1,
                                height: list.map(\.row).max()! - r0 + 1, problem: false))
            }
        }
        return out
    }

    var body: some View {
        GeometryReader { geo in
            let xs = Self.edges(editor.cols, length: geo.size.width), ys = Self.edges(editor.rows, length: geo.size.height)
            let sel = editor.selection
            let c0 = sel.map(\.col).min() ?? 0, c1 = sel.map(\.col).max() ?? 0
            let r0 = sel.map(\.row).min() ?? 0, r1 = sel.map(\.row).max() ?? 0
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05))
                ForEach(Self.tiles(editor), id: \.self) { t in
                    tile(t, frame: Self.rect(xs, ys, t.col, t.row, t.width, t.height))
                }
                if editor.stage != .size {
                    let selFrame = Self.rect(xs, ys, c0, r0, c1 - c0 + 1, r1 - r0 + 1)
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.opacity(sel.count > 1 ? 0.22 : 0))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(sel.count > 1 ? 0.9 : 0), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                        .frame(width: selFrame.width, height: selFrame.height).offset(x: selFrame.minX, y: selFrame.minY)
                    let cur = Self.rect(xs, ys, editor.cursor.col, editor.cursor.row, 1, 1)
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 3)
                        .frame(width: cur.width, height: cur.height).offset(x: cur.minX, y: cur.minY)
                }
                // the zone numbers above the selection and the cursor, on a chip of their colour (never under a line)
                ForEach(Self.tiles(editor).filter { $0.zone != nil }, id: \.self) { t in
                    label(t, frame: Self.rect(xs, ys, t.col, t.row, t.width, t.height))
                }
                if editor.stage == .weights { weightLabels(xs, ys) }
            }
        }
    }

    private func tile(_ t: Tile, frame: CGRect) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return ZStack {
            shape.fill(t.zone.map { ZoneColors.color($0).opacity(0.62) } ?? Color.clear)
            if t.zone == nil { shape.strokeBorder(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
            if t.problem { shape.strokeBorder(Color.red, lineWidth: 2) }
        }
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX, y: frame.minY)
    }

    private func label(_ t: Tile, frame: CGRect) -> some View {
        let z = t.zone ?? 0
        let size = min(26, max(11, frame.height * 0.3))
        return Text(String(editor.label(for: z)))
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, size * 0.4).padding(.vertical, size * 0.12)
            .background(Capsule().fill(ZoneColors.color(z)).shadow(color: .black.opacity(0.25), radius: 2, y: 1))
            .position(x: frame.midX, y: frame.midY)
    }

    private func weightLabels(_ xs: [Double], _ ys: [Double]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<editor.columnCount, id: \.self) { c in
                WeightBadge(value: editor.cols[c]).position(x: (xs[c] + xs[c + 1]) / 2, y: 12)
            }
            ForEach(0..<editor.rowCount, id: \.self) { r in
                WeightBadge(value: editor.rows[r]).position(x: 18, y: (ys[r] + ys[r + 1]) / 2)
            }
        }
    }

    /// The frame of `w × h` cells from (`col`, `row`), 2 pt inset.
    static func rect(_ xs: [Double], _ ys: [Double], _ col: Int, _ row: Int, _ w: Int, _ h: Int) -> CGRect {
        CGRect(x: xs[col] + 2, y: ys[row] + 2, width: max(0, xs[col + w] - xs[col] - 4), height: max(0, ys[row + h] - ys[row] - 4))
    }

    static func edges(_ weights: [Double], length: Double) -> [Double] {
        let total = weights.reduce(0, +)
        var out = [0.0]
        for w in weights { out.append(out.last! + length * w / max(total, 0.0001)) }
        return out
    }
}

struct WeightBadge: View {
    let value: Double
    var body: some View {
        Text(ConfigEditor.number(value))
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(.black.opacity(0.5)))
    }
}
