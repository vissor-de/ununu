// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// Where the user is on the map: the drilled path and the selected tile.
struct MapNavigation: Equatable, Sendable {
    /// Drilled tiles below All folders.
    private(set) var path: [MapTile] = []
    private(set) var selectionID: String?
    /// The tile a click opens: the one the user picked on this level, with a click or the arrow keys. A selection the
    /// app made itself (the default after drilling in or a new map, the folder just left after going back) is shown
    /// but not armed, so one click on it selects it and never drills straight back in.
    private(set) var armedID: String?
    /// Goes up by one each time the level changes (drill, back, the sidebar reset, a new map that loses part of the
    /// path), so an animation started before can tell it is out of date.
    private(set) var generation = 0

    /// One part of the path row: its name, the depth a click goes back to (0 is All folders; the volume leads there
    /// too) and whether it is the level shown now.
    struct Crumb: Equatable, Sendable {
        var name: String
        var depth: Int
        var isCurrent: Bool
    }

    /// The level shown now.
    func tiles(_ model: MapModel) -> [MapTile] { model.tiles(at: path) }

    func selected(_ model: MapModel) -> MapTile? {
        tiles(model).first { $0.id == selectionID }
    }

    /// Selects the largest tile that is not Free.
    mutating func selectDefault(_ model: MapModel) {
        selectionID = MapModel.defaultSelection(tiles(model))?.id
        armedID = nil
    }

    /// The user picks a tile (click or arrow keys): selected and armed.
    mutating func select(_ tile: MapTile) {
        selectionID = tile.id
        armedID = tile.id
    }

    /// A click: selects, or drills in when the user had already picked this tile and it has children. True when it
    /// drills.
    func drillsOnClick(_ tile: MapTile) -> Bool {
        armedID == tile.id && selectionID == tile.id && tile.canDrill
    }

    /// Opens `tile`. Only a tile of the level shown now: a drill started on another level (an animation finishing
    /// after the user went back) does nothing, so going back is never undone.
    mutating func drill(into tile: MapTile, _ model: MapModel) {
        guard tile.canDrill, tiles(model).contains(where: { $0.id == tile.id }) else { return }
        path.append(tile)
        generation &+= 1
        selectDefault(model)
    }

    /// Back to `depth` parts below All folders (0 is All folders). The tile left is selected, not armed.
    mutating func pop(to depth: Int) {
        guard depth < path.count, depth >= 0 else { return }
        let left = path[depth]
        path = Array(path.prefix(depth))
        generation &+= 1
        selectionID = left.id
        armedID = nil
    }

    /// Escape, the mouse back button and the swipe: one level up.
    mutating func back() {
        pop(to: path.count - 1)
    }

    /// Clicking Space map in the sidebar while on the map: back to the top, the largest tile selected.
    mutating func reset(_ model: MapModel) {
        path = []
        generation &+= 1
        selectDefault(model)
    }

    /// After a new map: the same level, with fresh sizes. When a folder of the path is gone, the nearest parent that
    /// still exists. The selection stays when its tile is still on the level, else the largest tile is selected.
    mutating func rebuild(_ model: MapModel) {
        let resolved = model.resolvePrefix(path)
        if resolved.count < path.count { generation &+= 1 }
        path = resolved
        let level = tiles(model)
        if !level.contains(where: { $0.id == selectionID }) { selectDefault(model) }
        if let armed = armedID, armed != selectionID || !level.contains(where: { $0.id == armed }) { armedID = nil }
    }

    /// The breadcrumb: the volume, All folders, then each drilled level.
    func crumbs(_ model: MapModel) -> [String] {
        [model.volumeName, "All folders"] + path.map(\.name)
    }

    /// The path row with where each part leads.
    func crumbList(_ model: MapModel) -> [Crumb] {
        let names = crumbs(model)
        return names.enumerated().map { index, name in
            Crumb(name: name, depth: max(0, index - 1), isCurrent: index == names.count - 1)
        }
    }

    /// The path row when it does not fit: the first `keepFirst` parts and the last `keepLast`, the parts between
    /// gathered in one "…" part whose menu lists them. The volume and the current level always stay.
    static func collapse(_ crumbs: [Crumb], keepFirst: Int, keepLast: Int)
        -> (head: [Crumb], hidden: [Crumb], tail: [Crumb]) {
        let first = max(1, keepFirst), last = max(1, keepLast)
        guard crumbs.count > first + last else { return (crumbs, [], []) }
        return (Array(crumbs.prefix(first)), Array(crumbs.dropFirst(first).dropLast(last)), Array(crumbs.suffix(last)))
    }
}
