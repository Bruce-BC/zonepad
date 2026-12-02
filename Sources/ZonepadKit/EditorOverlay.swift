import AppKit
import ZonepadCore

/// §16.17 ZP-46: where the split editor's cells sit on the monitor (AX coordinates) — the editor's own weights over the
/// monitor's usable area, so the preview has the monitor's real proportions.
enum SplitEditorLayout {
    static let gap = 4.0

    static func cellFrames(_ e: SplitEditor, usable: Rect, gap: Double = gap) -> [GridCell: Rect] {
        var out: [GridCell: Rect] = [:]
        for r in 0..<e.rowCount {
            for c in 0..<e.columnCount {
                out[GridCell(col: c, row: r)] = frame(CellRect(col: c, row: r, width: 1, height: 1), e, usable: usable, gap: gap)
            }
        }
        return out
    }

    static func frame(_ cells: CellRect, _ e: SplitEditor, usable: Rect, gap: Double = gap) -> Rect {
        LayoutEngine.frame(for: cells, columnWeights: e.cols, rowWeights: e.rows, usable: usable, gap: gap)
    }

    /// Each painted zone's bounding cells (one rectangle per slot; a non-rectangular zone's box is not drawn whole).
    static func zones(_ e: SplitEditor) -> [Int: CellRect] {
        var box: [Int: (c0: Int, r0: Int, c1: Int, r1: Int)] = [:]
        for (r, row) in e.grid.enumerated() {
            for (c, v) in row.enumerated() {
                guard let v else { continue }
                if let b = box[v] { box[v] = (min(b.c0, c), min(b.r0, r), max(b.c1, c), max(b.r1, r)) } else { box[v] = (c, r, c, r) }
            }
        }
        return box.mapValues { CellRect(col: $0.c0, row: $0.r0, width: $0.c1 - $0.c0 + 1, height: $0.r1 - $0.r0 + 1) }
    }
}

/// The editors' key hints (top of the display; §20.1 left-hand keys, aliases in the manual).
enum EditorCaption {
    static let slots = "분할 편집 — 칸 키 (1 2 3 q w e a s d z x c) · esc 뒤로"

    static func splitEditor(_ preset: PresetKey, _ e: SplitEditor) -> String {
        let confirm = e.confirmKey.name
        switch e.stage {
        case .size:
            return "\(preset.rawValue) 크기 \(e.columnCount) × \(e.rowCount) — a d 열 · w s 행 · \(confirm) 다음 · x 칸 비우기 · esc 취소"
        case .paint:
            return "\(preset.rawValue) 구역 — w a s d 커서 · shift 선택 · 1–9 구역 · x 지우기 · \(confirm) 다음 · esc 뒤로"
        case .weights:
            return "\(preset.rawValue) 비율 — q e 열 · shift+q e 행 · w a s d 커서 · \(confirm) 저장 · esc 뒤로"
        }
    }

    static func monitorOrder(_ e: MonitorOrderEditor) -> String {
        "새 \(e.pressed.count + 1)번이 될 모니터의 지금 번호 — z 되돌리기 · c 기본 순서 · space 저장 · esc 취소"
    }
}

/// Drawing of the editor scenes on the content layer (flipped, display-local), in the overlay's look: label white,
/// soft outline, the cursor ring family; red = what keeps the grid from being saved (§16.17).
enum EditorPainter {
    static func drawSplitEditor(_ e: SplitEditor, preset: PresetKey, usable: Rect, displayFrame: Rect, bounds: CGRect,
                                style: OverlayStyle) {
        func local(_ r: Rect) -> CGRect {
            CGRect(x: r.x - displayFrame.x, y: r.y - displayFrame.y, width: r.width, height: r.height)
        }
        let cells = SplitEditorLayout.cellFrames(e, usable: usable)
        let broken = e.nonRectangularCells
        // cells: a faint frame each; the selection (paint) or the cursor's column and row (weights) lit
        for (cell, frame) in cells {
            let r = local(frame)
            var lit = false
            switch e.stage {
            case .size: break
            case .paint: lit = e.selection.contains(cell)
            case .weights: lit = cell.col == e.cursor.col || cell.row == e.cursor.row
            }
            if lit {
                NSColor(white: 1, alpha: e.stage == .weights ? 0.08 : 0.16).setFill()
                NSBezierPath(rect: r).fill()
            }
            if e.grid[cell.row][cell.col] == nil {
                stroke(r, color: NSColor.systemRed.withAlphaComponent(0.9), width: 2 * style.borderScale, dashed: true)
            } else if broken.contains(cell) {
                stroke(r, color: .systemRed, width: 3 * style.borderScale)
            } else {
                stroke(r, color: NSColor(white: style.labelWhite, alpha: 0.18), width: style.borderScale)
            }
        }
        // zones: the rectangle and its label; a broken zone labels each of its cells
        for (zone, box) in SplitEditorLayout.zones(e) {
            let text = String(e.label(for: zone))
            if broken.contains(where: { e.grid[$0.row][$0.col] == zone }) {
                for (cell, frame) in cells where e.grid[cell.row][cell.col] == zone {
                    let r = local(frame)
                    LabelPainter.draw(text, in: r, size: labelSize(r), style: style)
                }
                continue
            }
            let r = local(SplitEditorLayout.frame(box, e, usable: usable))
            stroke(r, color: NSColor(white: style.labelWhite, alpha: 0.6), width: style.borderScale)
            LabelPainter.draw(text, in: r, size: labelSize(r), style: style)
        }
        // the cursor (paint, weights)
        if e.stage != .size, let c = cells[e.cursor] { ring(local(c), style: style) }
        // weights above the columns and left of the rows
        if e.stage == .weights {
            for c in 0..<e.columnCount {
                guard let f = cells[GridCell(col: c, row: 0)] else { continue }
                let r = local(f)
                badge(weight(e.cols[c]), at: CGPoint(x: r.midX, y: r.minY + 22), style: style)
            }
            for row in 0..<e.rowCount {
                guard let f = cells[GridCell(col: 0, row: row)] else { continue }
                let r = local(f)
                badge(weight(e.rows[row]), at: CGPoint(x: r.minX + 34, y: r.midY), style: style)
            }
        }
        CaptionPainter.draw(EditorCaption.splitEditor(preset, e), bounds: bounds, style: style)
    }

    /// Every monitor: its number now (faint once pressed) and, pressed, its new number in a bright circle.
    static func drawMonitorOrder(_ e: MonitorOrderEditor, displays: [DisplayInfo], displayID: String, bounds: CGRect,
                                 style: OverlayStyle) {
        guard let i = displays.firstIndex(where: { $0.id == displayID }) else { return }
        let n = i + 1, size = min(bounds.width, bounds.height) * 0.25
        let next = e.newNumber(of: n)
        LabelPainter.draw("\(n)", in: bounds, size: size, alpha: next == nil ? 1 : 0.35, style: style)
        if let next {
            let side = size * 0.6
            let circle = CGRect(x: bounds.midX + size * 0.35, y: bounds.midY - size * 0.55, width: side, height: side)
            PickerCardStyle.drawOrder(next, in: circle, style: style)
        }
        CaptionPainter.draw(EditorCaption.monitorOrder(e), bounds: bounds, style: style)
    }

    private static func labelSize(_ r: CGRect) -> Double { (min(r.width, r.height) * 0.3).clamped(to: 18...160) }

    private static func weight(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.2f", v).replacingOccurrences(of: "0$", with: "", options: .regularExpression)
    }

    private static func badge(_ text: String, at c: CGPoint, style: OverlayStyle) {
        let h = 26.0, w = 56.0
        let r = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
        let pill = NSBezierPath(roundedRect: r, xRadius: h / 2, yRadius: h / 2)
        NSColor(white: 0.10, alpha: 0.85 * style.labelAlpha).setFill()
        pill.fill()
        LabelPainter.draw(text, in: r, size: 15, style: style)
    }

    private static func ring(_ r: CGRect, style: OverlayStyle) {
        let w = 3 * style.borderScale
        let radius = min(r.width, r.height) * RecentTileStyle.cornerRatio
        let path = NSBezierPath(roundedRect: r.insetBy(dx: w / 2 + 2, dy: w / 2 + 2), xRadius: radius, yRadius: radius)
        path.lineWidth = w
        NSColor(white: style.labelWhite, alpha: 0.95 * style.labelAlpha).setStroke()
        path.stroke()
    }

    private static func stroke(_ r: CGRect, color: NSColor, width: Double, dashed: Bool = false) {
        let path = NSBezierPath(rect: r.insetBy(dx: width / 2, dy: width / 2))
        path.lineWidth = width
        if dashed { path.setLineDash([8, 6], count: 2, phase: 0) }
        color.setStroke()
        path.stroke()
    }
}
