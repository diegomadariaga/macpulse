import Foundation
import CoreGraphics

public struct TreemapTile: Identifiable, Sendable, Equatable {
    public let id: URL
    public let node: DiskNode
    public let rect: CGRect
    public let share: Double
    public let colorIndex: Int

    public init(node: DiskNode, rect: CGRect, share: Double, colorIndex: Int) {
        self.id = node.url
        self.node = node
        self.rect = rect
        self.share = share
        self.colorIndex = colorIndex
    }
}

/// Algoritmo Squarified Treemap (Bruls, Huizing, van Wijk) para representar carpetas y archivos
/// con áreas estrictamente proporcionales y relaciones de aspecto equilibradas.
public enum TreemapLayout {
    private struct WeightedItem {
        let node: DiskNode
        let area: Double
        let share: Double
        let colorIndex: Int
    }

    public static func layout(
        nodes: [DiskNode],
        in bounds: CGRect,
        maxTiles: Int = 28
    ) -> [TreemapTile] {
        guard bounds.width > 1, bounds.height > 1 else { return [] }

        let positive =
            nodes
            .filter { $0.sizeBytes > 0 }
            .sorted { $0.sizeBytes > $1.sizeBytes }
        guard !positive.isEmpty else { return [] }

        let limited = Array(positive.prefix(max(1, maxTiles)))
        let totalBytes = limited.reduce(0.0) { $0 + Double($1.sizeBytes) }
        guard totalBytes > 0 else { return [] }

        let totalArea = Double(bounds.width * bounds.height)

        let items = limited.enumerated().map { idx, node in
            let share = Double(node.sizeBytes) / totalBytes
            return WeightedItem(
                node: node,
                area: share * totalArea,
                share: share,
                colorIndex: idx
            )
        }

        var tiles: [TreemapTile] = []
        tiles.reserveCapacity(items.count)

        var remainingRect = bounds
        var cursor = 0

        while cursor < items.count, remainingRect.width > 0.5, remainingRect.height > 0.5 {
            let shortSide = Double(min(remainingRect.width, remainingRect.height))
            var row: [WeightedItem] = [items[cursor]]
            var rowArea = items[cursor].area
            cursor += 1

            while cursor < items.count {
                let candidate = items[cursor]
                let currentWorst = worstAspectRatio(row: row, rowArea: rowArea, sideLength: shortSide)
                var nextRow = row
                nextRow.append(candidate)
                let nextArea = rowArea + candidate.area
                let nextWorst = worstAspectRatio(row: nextRow, rowArea: nextArea, sideLength: shortSide)

                if nextWorst <= currentWorst {
                    row = nextRow
                    rowArea = nextArea
                    cursor += 1
                } else {
                    break
                }
            }

            // Posicionar la fila a lo largo del lado más corto del rectángulo restante
            let horizontalLayout = remainingRect.width >= remainingRect.height
            if horizontalLayout {
                let stripWidth = rowArea / max(0.0001, Double(remainingRect.height))
                let clampedWidth = min(Double(remainingRect.width), stripWidth)
                var y = Double(remainingRect.minY)
                for item in row {
                    let h = clampedWidth > 0 ? (item.area / clampedWidth) : 0
                    let clampedH = min(Double(remainingRect.maxY) - y, max(0, h))
                    let tileRect = CGRect(x: Double(remainingRect.minX), y: y, width: clampedWidth, height: clampedH)
                    tiles.append(TreemapTile(node: item.node, rect: tileRect, share: item.share, colorIndex: item.colorIndex))
                    y += clampedH
                }
                remainingRect = CGRect(
                    x: remainingRect.minX + CGFloat(clampedWidth),
                    y: remainingRect.minY,
                    width: max(0, remainingRect.width - CGFloat(clampedWidth)),
                    height: remainingRect.height
                )
            } else {
                let stripHeight = rowArea / max(0.0001, Double(remainingRect.width))
                let clampedHeight = min(Double(remainingRect.height), stripHeight)
                var x = Double(remainingRect.minX)
                for item in row {
                    let w = clampedHeight > 0 ? (item.area / clampedHeight) : 0
                    let clampedW = min(Double(remainingRect.maxX) - x, max(0, w))
                    let tileRect = CGRect(x: x, y: Double(remainingRect.minY), width: clampedW, height: clampedHeight)
                    tiles.append(TreemapTile(node: item.node, rect: tileRect, share: item.share, colorIndex: item.colorIndex))
                    x += clampedW
                }
                remainingRect = CGRect(
                    x: remainingRect.minX,
                    y: remainingRect.minY + CGFloat(clampedHeight),
                    width: remainingRect.width,
                    height: max(0, remainingRect.height - CGFloat(clampedHeight))
                )
            }
        }

        return tiles
    }

    private static func worstAspectRatio(
        row: [WeightedItem],
        rowArea: Double,
        sideLength: Double
    ) -> Double {
        guard !row.isEmpty, rowArea > 0, sideLength > 0 else { return .infinity }
        let s2 = sideLength * sideLength
        let area2 = rowArea * rowArea
        var minArea = Double.infinity
        var maxArea = 0.0
        for item in row {
            if item.area < minArea { minArea = item.area }
            if item.area > maxArea { maxArea = item.area }
        }
        guard minArea > 0 else { return .infinity }
        return max((s2 * maxArea) / area2, area2 / (s2 * minArea))
    }
}
