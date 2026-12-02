import Foundation

public enum LayoutEngine {
    public static func frame(for cells: CellRect, in grid: PresetGrid, usable: Rect, gap: Double) -> Rect {
        frame(for: cells, columnWeights: grid.columnWeights, rowWeights: grid.rowWeights, usable: usable, gap: gap)
    }

    /// Same rule from bare weights (§16.17: the split editor's preview before the grid is valid).
    public static func frame(for cells: CellRect, columnWeights: [Double], rowWeights: [Double], usable: Rect,
                             gap: Double) -> Rect {
        let edgesX = edges(weights: columnWeights, origin: usable.x, length: usable.width)
        let edgesY = edges(weights: rowWeights, origin: usable.y, length: usable.height)
        let endCol = cells.col + cells.width, endRow = cells.row + cells.height
        let minX = edgesX[cells.col] + (cells.col == 0 ? gap : (gap / 2).rounded(.up))
        let maxX = edgesX[endCol] - (endCol == columnWeights.count ? gap : (gap / 2).rounded(.down))
        let minY = edgesY[cells.row] + (cells.row == 0 ? gap : (gap / 2).rounded(.up))
        let maxY = edgesY[endRow] - (endRow == rowWeights.count ? gap : (gap / 2).rounded(.down))
        return Rect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func edges(weights: [Double], origin: Double, length: Double) -> [Double] {
        let total = weights.reduce(0, +)
        var acc = 0.0
        var result = [(origin + length * acc / total).rounded()]
        for w in weights {
            acc += w
            result.append((origin + length * acc / total).rounded())
        }
        return result
    }
}
