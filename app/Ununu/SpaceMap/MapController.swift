// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Observation
import UnunuScan

/// The Space map's state: the map built from the last scan, where the user is on it, and the simulator runtime
/// names. Building the map runs off the main actor; the tiles, the selected tile and its bars are worked out once per
/// map, cleanable list, level and free figure, not on every render. The cleanable figures come from the same list as
/// Cleanable (the age setting and "Clean anyway" applied) and follow it at once, without building the map again.
/// Never starts a scan.
@MainActor
@Observable
final class MapController {
    /// Built from the last finished scan (or the cached one at launch); kept while a scan runs. The Free tile is
    /// scanned too; screens show `liveMap`.
    private(set) var map: MapModel?
    var navigation = MapNavigation()
    /// Human names of simulator runtime folders by display path, resolved once per scan.
    private(set) var runtimeNames: [String: String] = [:]
    /// Goes up by one each time a new map is shown, so the caches below know it changed.
    private(set) var mapVersion = 0

    @ObservationIgnored private let scan: ScanController
    @ObservationIgnored private let freeBytes: () -> Int64?
    /// Cleanable's items as they are now (the age setting and "Clean anyway" applied), with a key that changes when
    /// they do. AppModel sets it; until then, the scan's matches as they are.
    @ObservationIgnored var cleanable: () -> (key: CleanableKey, matches: [MatchedItem])
    /// The inputs of the map being built or shown; a refresh with the same inputs does nothing.
    @ObservationIgnored private var mapKey: String?
    @ObservationIgnored private var liveCache: (version: Version, free: Int64?, map: MapModel?)?
    @ObservationIgnored private var levelCache: (version: Version, free: Int64?, path: [String], tiles: [MapTile])?
    @ObservationIgnored private var barsCache: (version: Version, free: Int64?, tileID: String, bars: [MapBar])?

    /// The map built and the cleanable list applied to it.
    private struct Version: Equatable {
        var map: Int
        var cleanable: CleanableKey
    }

    init(scan: ScanController, freeBytes: @escaping () -> Int64?) {
        self.scan = scan
        self.freeBytes = freeBytes
        cleanable = { [weak scan] in
            (CleanableKey(matches: scan?.matchesVersion ?? 0, staleDays: 0, cleanAnyway: []), scan?.matches ?? [])
        }
    }

    /// The map with Cleanable's figures and the Free tile at the live free figure.
    var liveMap: MapModel? {
        let current = cleanable()
        let version = Version(map: mapVersion, cleanable: current.key), free = freeBytes()
        if let cached = liveCache, cached.version == version, cached.free == free { return cached.map }
        let live = map?.withMatches(MapModel.counted(current.matches)).withFree(free)
        liveCache = (version, free, live)
        return live
    }

    private var version: Version { Version(map: mapVersion, cleanable: cleanable().key) }

    /// The tiles of the level shown now.
    func tiles(_ map: MapModel) -> [MapTile] {
        let version = version, free = freeBytes(), path = navigation.path.map(\.id)
        if let cached = levelCache, cached.version == version, cached.free == free, cached.path == path {
            return cached.tiles
        }
        let tiles = navigation.tiles(map)
        levelCache = (version, free, path, tiles)
        return tiles
    }

    /// The selected tile of the level shown now.
    func selected(_ map: MapModel) -> MapTile? {
        let id = navigation.selectionID
        return tiles(map).first { $0.id == id }
    }

    /// The detail panel's bars for `tile`.
    func bars(_ map: MapModel, for tile: MapTile) -> [MapBar] {
        let version = version, free = freeBytes()
        if let cached = barsCache, cached.version == version, cached.free == free, cached.tileID == tile.id {
            return cached.bars
        }
        let bars = map.bars(for: tile)
        barsCache = (version, free, tile.id, bars)
        return bars
    }

    /// Clicking Space map in the sidebar while on the map: back to the top.
    func goToTop() {
        guard let map = liveMap ?? map else { return }
        navigation.reset(map)
    }

    /// Builds the map from the scan ScanController holds, off the main actor; never starts a scan. While a scan runs the
    /// shown map stays. A build whose inputs changed before it finished is dropped.
    func refresh() {
        guard let disk = scan.diskScan else { return }
        if map != nil && scan.isRunning { return }
        let key = "\(disk.overview.scannedAt.timeIntervalSince1970)-\(scan.hasMatched)-\(scan.matches.count)-\(runtimeNames.count)"
        guard key != mapKey else { return }
        mapKey = key
        let matches = MapModel.counted(scan.matches)
        let names = runtimeNames
        Task {
            let built = await Task.detached(priority: .userInitiated) { () -> MapModel in
                let volume = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
                return MapModel(overview: disk.overview, tree: disk.tree, context: DiskScanner.context, matches: matches,
                                volumeName: volume ?? "Macintosh HD",
                                partial: disk.overview.partial && disk.overview.fullDiskAccess != .granted,
                                displayNames: names)
            }.value
            guard key == mapKey else { return }
            show(built)
        }
    }

    private func show(_ built: MapModel) {
        let first = map == nil
        map = built
        mapVersion &+= 1
        if first { navigation.selectDefault(built) } else { navigation.rebuild(built) }
    }

    /// Names the simulator runtime folders of the scan: their Info.plist, else `xcrun simctl runtime list -j` (run at
    /// most once per scan, 5 s at most, only when a plist did not say), else "Simulator runtime".
    func resolveRuntimeNames() async {
        guard let disk = scan.diskScan else { return }
        let tree = disk.tree, dataRoot = DiskScanner.context.dataRoot
        let names = await Task.detached(priority: .utility) { () -> [String: String] in
            let folders = MapModel.runtimeFolders(in: tree, dataRoot: dataRoot)
            guard !folders.isEmpty else { return [:] }
            let infos = Dictionary(folders.map { ($0, SimulatorNames.readInfo($0)) }, uniquingKeysWith: { first, _ in first })
            let needsSimctl = folders.contains { folder in
                infos[folder].flatMap { $0 }.flatMap { SimulatorNames.name(info: $0, path: folder) } == nil
            }
            let runtimes = needsSimctl ? SimulatorNames.runSimctl().map(SimulatorNames.parseSimctl) ?? [] : []
            return Dictionary(folders.map { ($0, SimulatorNames.resolve($0, info: infos[$0] ?? nil, runtimes: runtimes)) },
                              uniquingKeysWith: { first, _ in first })
        }.value
        guard names != runtimeNames else { return }
        runtimeNames = names
        refresh()
    }
}
