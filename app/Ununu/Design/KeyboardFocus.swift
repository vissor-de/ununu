// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CoreGraphics
import Foundation

/// Keyboard movement for the app's custom lists and the Space map, as pure functions so they can be tested without a
/// window. The containers never show a focus ring (`focusableContainer`); the row or tile these functions pick shows
/// the normal selection highlight.
enum KeyboardFocus {
    /// The row `step` rows from `current` in `ids` (visual order), stopping at the ends. With nothing focused yet, the
    /// first row for a step down and the last for a step up.
    static func move<ID: Equatable>(_ current: ID?, by step: Int, in ids: [ID]) -> ID? {
        guard !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else {
            return step >= 0 ? ids.first : ids.last
        }
        return ids[min(max(index + step, 0), ids.count - 1)]
    }

    enum Direction: Sendable, CaseIterable {
        case up, down, left, right
    }

    /// The tile nearest to `current` in `direction`: among tiles whose centre lies that way, the one with the smallest
    /// distance, where distance across the direction counts double, so a tile straight ahead wins over a closer one
    /// off to the side. Nil when nothing lies that way. With nothing focused yet, the first tile in `tiles` order.
    static func nearest<ID: Hashable>(from current: ID?, _ direction: Direction, tiles: [(id: ID, frame: CGRect)]) -> ID? {
        guard let current, let origin = tiles.first(where: { $0.id == current })?.frame else { return tiles.first?.id }
        let from = CGPoint(x: origin.midX, y: origin.midY)
        var best: (id: ID, score: CGFloat)?
        for tile in tiles where tile.id != current {
            let to = CGPoint(x: tile.frame.midX, y: tile.frame.midY)
            let along: CGFloat, across: CGFloat
            switch direction {
            case .up: (along, across) = (from.y - to.y, abs(to.x - from.x))
            case .down: (along, across) = (to.y - from.y, abs(to.x - from.x))
            case .left: (along, across) = (from.x - to.x, abs(to.y - from.y))
            case .right: (along, across) = (to.x - from.x, abs(to.y - from.y))
            }
            guard along > 0.5 else { continue }
            let score = along + 2 * across
            if let current = best, score >= current.score { continue }
            best = (tile.id, score)
        }
        return best?.id
    }
}
