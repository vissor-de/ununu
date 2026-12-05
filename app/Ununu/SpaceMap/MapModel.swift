// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CoreGraphics
import Foundation
import UnunuRules
import UnunuScan

/// The Space map's data, from the last scan's overview and retained tree and the rule matches. Pure and read-only.
struct MapModel: Sendable {
    static let maxTiles = 12
    static let gap: CGFloat = 8
    fileprivate static let otherName = "Other"
    fileprivate static let managedName = "macOS managed"

    let volumeName: String
    let partial: Bool
    /// The "All folders" level before grouping: each area with bytes, then Free.
    private(set) var topChildren: [MapTile]
    /// Used space the scan could not see (System, Preboot, VM and update volumes).
    private let unmeasuredBytes: Int64

    private let nodes: [String: ScanNode]
    /// Bytes of each area inside each node's subtree, by display path.
    private let areaBytes: [String: [Area: Int64]]
    private let areaOf: [String: Area]
    /// Display paths of each area's roots, largest first.
    private let roots: [Area: [AreaAssignment.Root]]
    /// Counted matches, each path once and none inside another, with their area.
    private var matches: [(match: MapMatch, area: Area?)]
    /// Matched bytes at or below each display path, by the area of the match (nil when it has none).
    private var cleanableBelow: [String: [Area?: Int64]]
    /// Human names by display path (simulator runtimes, SimulatorNames).
    private let displayNames: [String: String]
    /// The home folder as a display path, for "(your user)".
    private let home: String

    init(overview: DiskOverview, tree: ScanNode, context: OverviewContext, matches: [MapMatch], volumeName: String,
         partial: Bool = false, displayNames: [String: String] = [:]) {
        self.volumeName = volumeName
        self.partial = partial
        self.displayNames = displayNames
        home = Self.displayPath(context.home, dataRoot: context.dataRoot)
        unmeasuredBytes = overview.unmeasuredBytes
        let dataRoot = context.dataRoot
        func display(_ path: String) -> String { Self.displayPath(path, dataRoot: dataRoot) }

        let assignment = OverviewBuilder.areaAssignment(tree, context: context)
        var nodes: [String: ScanNode] = [:]
        var areaBytes: [String: [Area: Int64]] = [:]
        var areaOf: [String: Area] = [:]
        @discardableResult
        func visit(_ node: ScanNode) -> [Area: Int64] {
            var bytes: [Area: Int64] = [:]
            for child in node.children {
                for (area, value) in visit(child) { bytes[area, default: 0] += value }
            }
            let own = node.allocatedSize - node.children.reduce(0) { $0 + $1.allocatedSize }
            let area = assignment.areaOf[node.path] ?? .systemAndMacOS
            bytes[area, default: 0] += max(0, own)
            let path = display(node.path)
            nodes[path] = node
            areaBytes[path] = bytes
            areaOf[path] = area
            return bytes
        }
        visit(tree)
        self.nodes = nodes
        self.areaBytes = areaBytes
        self.areaOf = areaOf
        roots = assignment.roots.mapValues { $0.map { AreaAssignment.Root(path: display($0.path), isContainer: $0.isContainer) } }

        (matches: self.matches, below: cleanableBelow) = Self.locate(matches, areaOf: areaOf)

        // All folders: the overview's areas with bytes, then Free.
        var top: [MapTile] = []
        for usage in overview.areas {
            guard let bytes = usage.bytes, bytes > 0 else { continue }
            if usage.area == .free {
                // Free space never rounds up on screen: the tile holds the figure rounded down.
                top.append(MapTile(id: "free", kind: .free, name: Area.free.displayName, bytes: EdgeStates.roundedDown(bytes),
                                   cleanableBytes: 0,
                                   paths: [], area: nil, canDrill: false))
                continue
            }
            guard usage.area != .snapshots else { continue }
            top.append(MapTile(id: "area:\(usage.area.rawValue)", kind: .area(usage.area), name: usage.area.displayName,
                               bytes: bytes, cleanableBytes: 0, paths: (roots[usage.area] ?? []).map(\.path),
                               area: usage.area, canDrill: false))
        }
        topChildren = top
        // Cleanable and drillability need the stored properties.
        let model = self
        topChildren = top.map { tile in
            var tile = tile
            tile.cleanableBytes = model.cleanable(paths: tile.paths, area: tile.area)
            tile.canDrill = tile.kind != .free && !model.children(of: tile).isEmpty
            return tile
        }
    }

    /// Each path once, and none inside another counted path: a match is dropped when it or one of its parent folders
    /// was kept already (a parent sorts before its children, so one pass is enough). Each with the area of the nearest
    /// retained folder at or above it, and the matched bytes at or below each path.
    private static func locate(_ matches: [MapMatch], areaOf: [String: Area])
        -> (matches: [(match: MapMatch, area: Area?)], below: [String: [Area?: Int64]]) {
        var kept: [MapMatch] = []
        var keptPaths: Set<String> = []
        for match in matches.sorted(by: { $0.path < $1.path }) where match.bytes > 0 {
            if selfAndParents(match.path).contains(where: keptPaths.contains) { continue }
            kept.append(match)
            keptPaths.insert(match.path)
        }
        let located: [(match: MapMatch, area: Area?)] = kept.map { match in
            var path = match.path
            while !path.isEmpty, areaOf[path] == nil, path != "/" { path = (path as NSString).deletingLastPathComponent }
            return (match, areaOf[path])
        }
        var below: [String: [Area?: Int64]] = [:]
        for entry in located {
            for path in selfAndParents(entry.match.path) { below[path, default: [:]][entry.area, default: 0] += entry.match.bytes }
        }
        return (located, below)
    }

    /// The same map with other cleanable matches: the hatched parts, the "can be cleaned" figures and the detail bars
    /// follow them; the tree, the areas and the sizes stay as scanned. Cheap: the tree is not walked again.
    func withMatches(_ matches: [MapMatch]) -> MapModel {
        var copy = self
        (matches: copy.matches, below: copy.cleanableBelow) = Self.locate(matches, areaOf: areaOf)
        let model = copy
        copy.topChildren = topChildren.map { tile in
            var tile = tile
            if tile.kind != .free { tile.cleanableBytes = model.cleanable(paths: tile.paths, area: tile.area) }
            return tile
        }
        return copy
    }

    /// Everything the map counts as cleanable, each path once.
    var cleanableTotal: Int64 { cleanableBelow["/"]?.values.reduce(0, +) ?? 0 }

    /// The same map with the Free tile at `bytes` (the live free figure). The rest stays as scanned; the tile resizes
    /// on the next layout. No Free tile is added when the scan had none.
    func withFree(_ bytes: Int64?) -> MapModel {
        guard let bytes, bytes > 0, let index = topChildren.firstIndex(where: { $0.kind == .free }) else { return self }
        let shown = EdgeStates.roundedDown(bytes)
        guard topChildren[index].bytes != shown else { return self }
        var copy = self
        copy.topChildren[index].bytes = shown
        return copy
    }

    /// The matches that count as cleanable: not in use and not a never rule (as Overview counts them).
    static func counted(_ matches: [MatchedItem]) -> [MapMatch] {
        matches.filter(OverviewMetrics.counts).map {
            MapMatch(path: $0.result.path, bytes: max(0, $0.result.allocatedSize), ruleId: $0.result.ruleId)
        }
    }

    // MARK: Paths

    /// "/System/Volumes/Data/Users/x" as "/Users/x"; the data root itself as "/".
    fileprivate static func displayPath(_ path: String, dataRoot: String) -> String {
        guard dataRoot != "/" else { return path }
        if path == dataRoot { return "/" }
        if path.hasPrefix(dataRoot + "/") { return String(path.dropFirst(dataRoot.count)) }
        return path
    }

    /// `path` and every folder above it, up to "/" (for "/a/b": "/a/b", "/a", "/").
    fileprivate static func selfAndParents(_ path: String) -> [String] {
        var result = [path]
        var current = path
        while current != "/" && !current.isEmpty {
            current = (current as NSString).deletingLastPathComponent
            result.append(current)
        }
        return result
    }

    /// True when `path` is `prefix` or lies below it, by whole components.
    static func path(_ path: String, isWithin prefix: String) -> Bool {
        if prefix == "/" { return path.hasPrefix("/") }
        return path == prefix || (path.hasPrefix(prefix) && path.dropFirst(prefix.count).first == "/")
    }

    // MARK: Levels

    /// A folder as a tile, showing only the bytes of `area` inside it.
    private func folderTile(_ path: String, area: Area) -> MapTile? {
        guard let node = nodes[path], let bytes = areaBytes[path]?[area], bytes > 0 else { return nil }
        let canDrill = node.children.contains { (areaBytes[childPath(of: path, node: $0)]?[area] ?? 0) > 0 }
        let name = path == "/" ? volumeName : displayNames[path] ?? (path as NSString).lastPathComponent
        return MapTile(id: "path:\(path)", kind: .folder, name: name,
                       bytes: bytes, cleanableBytes: cleanable(paths: [path], area: area), paths: [path], area: area,
                       canDrill: canDrill)
    }

    /// Every child of a tile, largest first, before grouping. All folders when `tile` is nil.
    func children(of tile: MapTile?) -> [MapTile] {
        guard let tile else { return topChildren }
        var result: [MapTile] = []
        switch tile.kind {
        case .free, .managed: return []
        case .other: return tile.members
        case .area(let area):
            if area == .systemAndMacOS && unmeasuredBytes > 0 {
                result.append(MapTile(id: "managed", kind: .managed, name: Self.managedName, bytes: unmeasuredBytes,
                                      cleanableBytes: 0, paths: [], area: area, canDrill: false))
            }
            for root in roots[area] ?? [] {
                if root.isContainer, let node = nodes[root.path] {
                    result += node.children.compactMap { folderTile(childPath(of: root.path, node: $0), area: area) }
                } else if let item = folderTile(root.path, area: area) {
                    result.append(item)
                }
            }
        case .folder:
            guard let path = tile.paths.first, let area = tile.area, let node = nodes[path] else { return [] }
            result = node.children.compactMap { folderTile(childPath(of: path, node: $0), area: area) }
        }
        // The same folder name twice at one level: the owner in plain words.
        let names = DuplicateNames.disambiguate(result.map { ($0.name, $0.kind == .folder ? $0.paths.first : nil) }, home: home)
        for index in result.indices { result[index].name = names[index] }
        return result.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
    }

    /// The display paths of simulator runtime folders in the retained tree, to name (SimulatorNames).
    static func runtimeFolders(in tree: ScanNode, dataRoot: String) -> [String] {
        var found: [String] = []
        func visit(_ node: ScanNode) {
            let path = displayPath(node.path, dataRoot: dataRoot)
            if SimulatorNames.isRuntimeFolder(path) { found.append(path) }
            node.children.forEach(visit)
        }
        visit(tree)
        return found
    }

    /// The display path of a child node: its parent's display path plus its name.
    private func childPath(of parent: String, node: ScanNode) -> String {
        parent == "/" ? "/" + node.name : parent + "/" + node.name
    }

    /// The tiles of a level: at most 12; children under 1% of the level or beyond 12, and the loose files of the
    /// level, gathered into one Other tile that cannot be drilled into.
    func tiles(at path: [MapTile]) -> [MapTile] {
        let parent = path.last
        let children = self.children(of: parent)
        let total = parent?.bytes ?? children.reduce(0) { $0 + $1.bytes }
        return Self.group(children, total: total, parent: parent)
    }

    static func group(_ children: [MapTile], total: Int64, parent: MapTile?) -> [MapTile] {
        let free = children.filter { $0.kind == .free }
        let others = children.filter { $0.kind != .free }.sorted { $0.bytes > $1.bytes }
        let childSum = children.reduce(0) { $0 + $1.bytes }
        let remainder = parent.map { max(0, $0.bytes - childSum) } ?? 0
        func large(_ tile: MapTile) -> Bool { tile.bytes * 100 >= total }
        let remainderShows = remainder > 0 && remainder * 100 >= total

        let fitsWithoutOther = others.allSatisfy(large) && others.count + free.count <= maxTiles && !remainderShows
        let limit = fitsWithoutOther ? others.count : maxTiles - 1 - free.count
        var kept: [MapTile] = []
        var grouped: [MapTile] = []
        for tile in others {
            if kept.count < limit && large(tile) { kept.append(tile) } else { grouped.append(tile) }
        }
        var result = kept
        if !grouped.isEmpty || remainderShows {
            let groupedCleanable = grouped.reduce(0) { $0 + $1.cleanableBytes }
            let looseCleanable = parent.map { max(0, $0.cleanableBytes - children.reduce(0) { $0 + $1.cleanableBytes }) } ?? 0
            result.append(MapTile(id: "other:\(parent?.id ?? "top")", kind: .other, name: otherName,
                                  bytes: grouped.reduce(0) { $0 + $1.bytes } + remainder,
                                  cleanableBytes: groupedCleanable + looseCleanable,
                                  paths: grouped.flatMap(\.paths), area: parent?.area, canDrill: false, members: grouped))
        }
        result += free
        return result.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
    }

    /// The longest start of `path` that still exists, with fresh tiles: the whole path when nothing is gone, else up
    /// to the nearest parent of the first part that is gone (empty: All folders).
    func resolvePrefix(_ path: [MapTile]) -> [MapTile] {
        var resolved: [MapTile] = []
        for crumb in path {
            guard let fresh = children(of: resolved.last).first(where: { $0.id == crumb.id }), fresh.canDrill else { break }
            resolved.append(fresh)
        }
        return resolved
    }

    // MARK: Cleanable

    /// Matched bytes under any of `paths` (in `area` only, when given). Read from the totals per folder worked out
    /// once in init; a path inside another of `paths` is counted once.
    func cleanable(paths: [String], area: Area?) -> Int64 {
        let distinct = Set(paths)
        let outermost = distinct.filter { path in !Self.selfAndParents(path).dropFirst().contains(where: distinct.contains) }
        return outermost.reduce(0) { sum, path in
            guard let totals = cleanableBelow[path] else { return sum }
            if let area { return sum + (totals[area] ?? 0) }
            return sum + totals.values.reduce(0, +)
        }
    }

    /// The rule with the most cleanable bytes under the tile.
    func largestRule(under tile: MapTile) -> String? {
        let paths = tile.kind == .other ? tile.members.flatMap(\.paths) : tile.paths
        var byRule: [String: Int64] = [:]
        for entry in matches where (tile.area == nil || entry.area == tile.area)
            && paths.contains(where: { Self.path(entry.match.path, isWithin: $0) }) {
            byRule[entry.match.ruleId, default: 0] += entry.match.bytes
        }
        return byRule.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
    }

    // MARK: Detail

    /// Up to 6 bars: every child when there are 6 or fewer, else the 5 largest and Other.
    func bars(for tile: MapTile) -> [MapBar] {
        let children = self.children(of: tile)
        func bar(_ child: MapTile) -> MapBar {
            MapBar(name: child.name, bytes: child.bytes, hasCleanable: child.cleanableBytes > 0, colour: child.colour)
        }
        if children.count <= 6 { return children.map(bar) }
        let rest = children.dropFirst(5)
        // The gathered bar keeps the colour of the tile it is part of.
        return children.prefix(5).map(bar)
            + [MapBar(name: Self.otherName, bytes: rest.reduce(0) { $0 + $1.bytes },
                      hasCleanable: rest.contains { $0.cleanableBytes > 0 }, colour: tile.colour)]
    }

    /// The largest tile that is not Free, selected when a level opens.
    static func defaultSelection(_ tiles: [MapTile]) -> MapTile? {
        tiles.filter { $0.kind != .free }.max { $0.bytes < $1.bytes }
    }
}
