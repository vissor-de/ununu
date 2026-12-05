// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CoreGraphics
import Foundation

/// How the Space map lays out and styles its tiles (Map.html): the squarified treemap, the type sizes, the pill and
/// the cleanable band. Pure.
extension MapModel {
    /// Squarified treemap of `values` (largest first) filling `rect`, `gap` between tiles and none at the edges.
    static func squarify(_ values: [Double], in rect: CGRect, gap: CGFloat = gap) -> [CGRect] {
        let outer = rect.insetBy(dx: -gap / 2, dy: -gap / 2)
        let total = values.reduce(0) { $0 + max(0, $1) }
        guard total > 0, outer.width > 0, outer.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(outer.width * outer.height) / total
        let areas = values.map { max(0, $0) * scale }
        var result = [CGRect](repeating: .zero, count: values.count)
        var remaining = outer
        var index = 0

        func worst(_ row: [Double], side: Double) -> Double {
            let sum = row.reduce(0, +)
            guard let maxValue = row.max(), let minValue = row.min(), minValue > 0, sum > 0 else { return .infinity }
            return max(side * side * maxValue / (sum * sum), sum * sum / (side * side * minValue))
        }

        while index < areas.count {
            if areas[index] <= 0 {
                result[index] = CGRect(origin: remaining.origin, size: .zero)
                index += 1
                continue
            }
            let side = Double(min(remaining.width, remaining.height))
            var row = [areas[index]]
            var rowIndices = [index]
            index += 1
            while index < areas.count, areas[index] > 0, worst(row + [areas[index]], side: side) <= worst(row, side: side) {
                row.append(areas[index])
                rowIndices.append(index)
                index += 1
            }
            let sum = row.reduce(0, +)
            // The last row takes all that is left, so rounding never leaves a strip.
            let isLast = index >= areas.count || areas[index...].allSatisfy { $0 <= 0 }
            if remaining.width >= remaining.height {
                let width = isLast ? Double(remaining.width) : sum / Double(remaining.height)
                var y = Double(remaining.minY)
                for (offset, value) in zip(rowIndices, row) {
                    let height = value / sum * Double(remaining.height)
                    result[offset] = CGRect(x: Double(remaining.minX), y: y, width: width, height: height)
                    y += height
                }
                remaining = CGRect(x: remaining.minX + width, y: remaining.minY,
                                   width: max(0, remaining.width - width), height: remaining.height)
            } else {
                let height = isLast ? Double(remaining.height) : sum / Double(remaining.width)
                var x = Double(remaining.minX)
                for (offset, value) in zip(rowIndices, row) {
                    let width = value / sum * Double(remaining.width)
                    result[offset] = CGRect(x: x, y: Double(remaining.minY), width: width, height: height)
                    x += width
                }
                remaining = CGRect(x: remaining.minX, y: remaining.minY + height,
                                   width: remaining.width, height: max(0, remaining.height - height))
            }
        }
        return result.map { frame in
            guard frame.width > 0, frame.height > 0 else { return CGRect(origin: frame.origin, size: .zero) }
            let inset = frame.insetBy(dx: gap / 2, dy: gap / 2)
            return inset.width > 0 && inset.height > 0 ? inset : CGRect(origin: inset.origin, size: .zero)
        }
    }

    /// Type and padding of a tile of `size` (Map.html).
    struct TileStyle: Equatable {
        var numberSize: CGFloat
        var unitSize: CGFloat
        /// Short tiles lay the size and name out in a row.
        var isRow: Bool
        var vertical: CGFloat
        var horizontal: CGFloat
    }

    static func style(for size: CGSize) -> TileStyle {
        if size.height < 80 { return TileStyle(numberSize: 20, unitSize: 12, isRow: true, vertical: 8, horizontal: 14) }
        let area = size.width * size.height
        let number: CGFloat = area > 90_000 ? 64 : area > 50_000 ? 48 : 36
        return TileStyle(numberSize: number, unitSize: 15, isRow: false, vertical: 16, horizontal: 18)
    }

    /// "<size> cleanable", or only "<size>" on tiles under 160 wide.
    static func pillText(_ bytes: Int64, width: CGFloat) -> String {
        width < 160 ? ByteSize(bytes).text : "\(ByteSize(bytes).text) cleanable"
    }

    /// Tiles under this height show no band and no pill; their tooltip has the cleanable size.
    fileprivate static let bandMinimumTileHeight: CGFloat = 80
    static let bandInset: CGFloat = 6
    fileprivate static let bandMinimumHeight: CGFloat = 34

    /// The cleanable band at the top of a tile (Map.html): its share of the tile's inner height (inset 6 on each
    /// side), at least 34 and at most that inner height. Nil when the tile has nothing cleanable or is under 80 tall.
    static func bandHeight(tileHeight: CGFloat, bytes: Int64, cleanableBytes: Int64) -> CGFloat? {
        guard cleanableBytes > 0, bytes > 0, tileHeight >= bandMinimumTileHeight else { return nil }
        let inner = tileHeight - 2 * bandInset
        let share = min(1, Double(cleanableBytes) / Double(bytes))
        return min(inner, max(bandMinimumHeight, (inner * share).rounded()))
    }

    /// Short tiles (under 80 tall) under 190 wide drop the name; the tooltip carries it.
    static func showsName(_ size: CGSize) -> Bool {
        !(size.height < 80 && size.width < 190)
    }
}
