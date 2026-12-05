// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// Where the user is on the map: the drilled path and the selected tile.
struct MapNavigation: Equatable, Sendable {
    /// Drilled tiles below All folders.
    private(set) var path: [MapTile] = []
    private(set) var selectionID: String?

    /// The level shown now.
    func tiles(_ model: MapModel) -> [MapTile] { model.tiles(at: path) }

    func selected(_ model: MapModel) -> MapTile? {
        tiles(model).first { $0.id == selectionID }
    }

    /// Selects the largest tile that is not Free.
    mutating func selectDefault(_ model: MapModel) {
        selectionID = MapModel.defaultSelection(tiles(model))?.id
    }

    mutating func select(_ tile: MapTile) {
        selectionID = tile.id
    }

    /// A click: selects, or drills in when the tile was already selected and has children. True when it drills.
    func drillsOnClick(_ tile: MapTile) -> Bool {
        selectionID == tile.id && tile.canDrill
    }

    mutating func drill(into tile: MapTile, _ model: MapModel) {
        guard tile.canDrill else { return }
        path.append(tile)
        selectDefault(model)
    }

    /// Back to `depth` parts below All folders (0 is All folders). The tile left is selected.
    mutating func pop(to depth: Int) {
        guard depth < path.count, depth >= 0 else { return }
        let left = path[depth]
        path = Array(path.prefix(depth))
        selectionID = left.id
    }

    /// Escape: one level up.
    mutating func back() {
        pop(to: path.count - 1)
    }

    /// After a new scan: the same path when it still exists (with fresh sizes), else All folders. The selection
    /// stays when its tile is still on the level.
    mutating func rebuild(_ model: MapModel) {
        if let resolved = model.resolve(path) {
            path = resolved
        } else {
            path = []
        }
        if selectionID == nil || !tiles(model).contains(where: { $0.id == selectionID }) { selectDefault(model) }
    }

    /// The breadcrumb: the volume, All folders, then each drilled level.
    func crumbs(_ model: MapModel) -> [String] {
        [model.volumeName, "All folders"] + path.map(\.name)
    }
}
