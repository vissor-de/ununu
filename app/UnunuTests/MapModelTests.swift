// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CoreGraphics
import Foundation
import Testing
import UnunuRules
import UnunuSafety
import UnunuScan

private let gb: Int64 = 1_000_000_000

/// A folder whose size is its own files plus its children.
private func dir(_ path: String, own: Int64 = 0, markers: Set<String> = [], _ children: [ScanNode] = []) -> ScanNode {
    ScanNode(path: path, name: (path as NSString).lastPathComponent, allocatedSize: own + children.reduce(0) { $0 + $1.allocatedSize },
             fileCount: 1, directoryCount: children.count, newestModification: nil, ownerUID: 501, fullyReadable: true,
             children: children, markers: markers)
}

private let context = OverviewContext(dataRoot: "/d", home: "/d/Users/me", projectRoots: ["~/Desktop"])

/// /Applications, a home with Library (Caches with Homebrew inside, Containers, Developer), a project on the Desktop
/// and a dot folder, /Library and /private.
private func tree(appsExtra: [ScanNode] = [], keepCaches: Bool = true) -> ScanNode {
    let caches = dir("/d/Users/me/Library/Caches", own: 2 * gb, [
        dir("/d/Users/me/Library/Caches/com.google.Chrome", own: 6 * gb),
        dir("/d/Users/me/Library/Caches/Homebrew", [dir("/d/Users/me/Library/Caches/Homebrew/downloads", own: 5 * gb)]),
    ])
    let library = dir("/d/Users/me/Library", own: gb, (keepCaches ? [caches] : []) + [
        dir("/d/Users/me/Library/Containers", own: 10 * gb),
        dir("/d/Users/me/Library/Developer", [dir("/d/Users/me/Library/Developer/Xcode", own: 15 * gb)]),
    ])
    let home = dir("/d/Users/me", own: gb, [
        library,
        dir("/d/Users/me/Desktop", own: gb, [
            dir("/d/Users/me/Desktop/web", own: gb, markers: ["package.json"], [dir("/d/Users/me/Desktop/web/node_modules", own: 3 * gb)]),
        ]),
        dir("/d/Users/me/.vscode", own: 4 * gb),
    ])
    return dir("/d", own: gb, [
        dir("/d/Applications", own: 0, [dir("/d/Applications/A.app", own: 50 * gb), dir("/d/Applications/B.app", own: 30 * gb)] + appsExtra),
        dir("/d/Users", [home]),
        dir("/d/Library", [dir("/d/Library/Fonts", own: 3 * gb)]),
        dir("/d/private", own: 40 * gb),
    ])
}

private func overview(_ bytes: [Area: Int64], free: Int64 = 80 * gb) -> DiskOverview {
    let capacity = VolumeCapacity(path: "/d", mountPoint: "/d", volumeName: "Data", fileSystem: "apfs", totalBytes: 500 * gb,
                                  availableBytes: free, availableForImportantUsageBytes: free,
                                  availableForOpportunisticUsageBytes: free, readAt: Date())
    var areas = Area.allCases.filter { $0 != .free && $0 != .snapshots }.map { AreaUsage(area: $0, bytes: bytes[$0] ?? 0, largest: []) }
    areas.append(AreaUsage(area: .snapshots, bytes: nil, largest: []))
    areas.append(AreaUsage(area: .free, bytes: free, largest: []))
    return DiskOverview(areas: areas, capacity: capacity, snapshotCount: 0, scannedBytes: 0, unmeasuredBytes: 0,
                        overcountBytes: 0, partial: false, unreadableCount: 0, scannedAt: Date(), duration: 1)
}

private let defaultOverview = overview([.apps: 80 * gb, .libraryAndAppData: 26 * gb, .developerTools: 20 * gb,
                                        .projects: 4 * gb, .userFiles: 2 * gb, .systemAndMacOS: 41 * gb])

private func model(_ matches: [MapMatch] = [], tree: ScanNode = tree(), overview: DiskOverview = defaultOverview) -> MapModel {
    MapModel(overview: overview, tree: tree, context: context, matches: matches, volumeName: "Macintosh HD")
}

private func tile(_ model: MapModel, _ id: String, in path: [MapTile] = []) throws -> MapTile {
    try #require(model.children(of: path.last).first { $0.id == id })
}

@Suite struct MapLayoutTests {
    @Test func squarifiedFillsWithoutOverlapsAndKeepsTheGaps() {
        let rect = CGRect(x: 0, y: 0, width: 736, height: 626)
        let valueSets: [[Double]] = [
            [121.4, 112.8, 83.2, 68.9, 61.7, 38.3, 7.2],
            [50, 30, 10, 5, 3, 1, 1],
            [1],
            (1...12).map { Double(13 - $0) * 3 },
        ]
        for values in valueSets {
            let frames = MapModel.squarify(values, in: rect)
            #expect(frames.count == values.count)
            for frame in frames {
                #expect(frame.minX >= -0.001 && frame.minY >= -0.001)
                #expect(frame.maxX <= rect.maxX + 0.001 && frame.maxY <= rect.maxY + 0.001)
            }
            for i in frames.indices {
                for j in frames.indices where j > i {
                    let a = frames[i], b = frames[j]
                    let apartX = max(b.minX - a.maxX, a.minX - b.maxX)
                    let apartY = max(b.minY - a.maxY, a.minY - b.maxY)
                    #expect(max(apartX, apartY) >= MapModel.gap - 0.001, "\(a) and \(b)")
                }
            }
            // Each tile plus half a gap around it covers the rect plus half a gap around it: no holes.
            let covered = frames.reduce(0.0) { $0 + Double(($1.width + MapModel.gap) * ($1.height + MapModel.gap)) }
            let whole = Double((rect.width + MapModel.gap) * (rect.height + MapModel.gap))
            #expect(abs(covered - whole) < 1, "\(values)")
            // Larger values get larger tiles.
            let areas = frames.map { Double($0.width * $0.height) }
            #expect(areas.first == areas.max())
        }
        #expect(MapModel.squarify([0, 0], in: rect).allSatisfy { $0.size == .zero })
    }

    @Test func tileStyles() {
        #expect(MapModel.style(for: CGSize(width: 346, height: 320)).numberSize == 64)
        #expect(MapModel.style(for: CGSize(width: 205, height: 316)).numberSize == 48)
        #expect(MapModel.style(for: CGSize(width: 138, height: 240)).numberSize == 36)
        let short = MapModel.style(for: CGSize(width: 138, height: 54))
        #expect(short == MapModel.TileStyle(numberSize: 20, unitSize: 12, isRow: true, vertical: 8, horizontal: 14))
        #expect(MapModel.pillText(14_200_000_000, width: 346) == "14.2 GB cleanable")
        #expect(MapModel.pillText(11_700_000_000, width: 138) == "11.7 GB")
    }
}

@Suite struct MapLevelTests {
    @Test func topLevelAreasAndFree() throws {
        let map = model()
        let names = map.tiles(at: []).map(\.name)
        #expect(names.contains("Free"))
        #expect(!names.contains("Trash") && !names.contains("Snapshots"))  // 0 bytes and unmeasured are left out
        #expect(MapModel.defaultSelection(map.tiles(at: []))?.name == "Apps")
        #expect(try tile(map, "free").canDrill == false)
    }

    @Test func twelveTilesAndOnePercentGoToOther() {
        func folder(_ index: Int, _ bytes: Int64) -> MapTile {
            MapTile(id: "path:/f\(index)", kind: .folder, name: "f\(index)", bytes: bytes, cleanableBytes: 0, paths: ["/f\(index)"],
                    area: .apps, canDrill: true)
        }
        // 20 children of 5 GB: 11 stay, 9 go to Other, 12 tiles in all.
        let many = (0..<20).map { folder($0, 5 * gb) }
        let parent = MapTile(id: "area:apps", kind: .area(.apps), name: "Apps", bytes: 100 * gb, cleanableBytes: 0,
                             paths: [], area: .apps, canDrill: true)
        let grouped = MapModel.group(many, total: 100 * gb, parent: parent)
        #expect(grouped.count == 12)
        let other = grouped.first { $0.kind == .other }
        #expect(other?.members.count == 9)
        #expect(other?.bytes == 45 * gb)
        #expect(other?.canDrill == false)

        // Under 1% goes to Other even when there are few children.
        let few = [folder(0, 90 * gb), folder(1, 9 * gb), folder(2, gb / 2), folder(3, gb / 2)]
        let small = MapModel.group(few, total: 100 * gb, parent: parent)
        #expect(small.map(\.name) == ["f0", "f1", "Other"])
        #expect(small.last?.bytes == gb)

        // Twelve children, all at least 1%, and nothing loose: no Other.
        let twelve = (0..<12).map { folder($0, 5 * gb) }
        let exact = MapTile(id: "area:apps", kind: .area(.apps), name: "Apps", bytes: 60 * gb, cleanableBytes: 0, paths: [],
                            area: .apps, canDrill: true)
        #expect(MapModel.group(twelve, total: 60 * gb, parent: exact).count == 12)
        #expect(!MapModel.group(twelve, total: 60 * gb, parent: exact).contains { $0.kind == .other })

        // Loose files of the level of 1% or more show as Other.
        let loose = MapModel.group([folder(0, 50 * gb)], total: 60 * gb, parent: exact)
        #expect(loose.map(\.name) == ["f0", "Other"])
        #expect(loose.last?.bytes == 10 * gb)
    }

    @Test func manyAppsOnTheRealLevel() throws {
        let extra = (0..<30).map { dir("/d/Applications/Small \($0).app", own: gb / 10) }
        let map = model(tree: tree(appsExtra: extra), overview: overview([.apps: 83 * gb, .systemAndMacOS: 41 * gb]))
        let apps = try tile(map, "area:apps")
        let level = map.tiles(at: [apps])
        #expect(level.count <= MapModel.maxTiles)
        #expect(level.map(\.name).prefix(2) == ["A.app", "B.app"])
        #expect(level.last?.name == "Other")
    }

    @Test func mergesTheChildrenOfAnAreaWithSeveralRoots() throws {
        let map = model()
        let library = try tile(map, "area:libraryAndAppData")
        #expect(Set(library.paths) == ["/Users/me/Library", "/Library", "/Users/me/.vscode"])
        let names = map.children(of: library).map(\.name)
        // ~/Library's children, /Library's children, and the dot folder itself; Developer belongs to Developer tools.
        #expect(names == ["Containers", "Caches", ".vscode", "Fonts"])
        // Caches shows only its own area: Homebrew (Developer tools) is not inside it.
        let caches = try #require(map.children(of: library).first { $0.name == "Caches" })
        #expect(caches.bytes == 8 * gb)
        #expect(map.children(of: caches).map(\.name) == ["com.google.Chrome"])
        #expect(map.children(of: map.children(of: caches)[0]).isEmpty)
        #expect(map.children(of: caches)[0].canDrill == false)

        let developer = try tile(map, "area:developerTools")
        #expect(map.children(of: developer).map(\.name) == ["Xcode", "downloads"])
        let projects = try tile(map, "area:projects")
        #expect(map.children(of: projects).map(\.name) == ["web"])
        #expect(map.children(of: projects)[0].paths == ["/Users/me/Desktop/web"])
    }

    @Test func macOSManagedSpaceHasItsOwnTile() throws {
        var withUnmeasured = defaultOverview
        withUnmeasured.unmeasuredBytes = 30 * gb
        withUnmeasured.areas = withUnmeasured.areas.map { usage in
            var usage = usage
            if usage.area == .systemAndMacOS { usage.bytes = 71 * gb }
            return usage
        }
        let map = model(overview: withUnmeasured)
        let system = try tile(map, "area:systemAndMacOS")
        #expect(system.revealPath == nil)
        let level = map.tiles(at: [system])
        let managed = try #require(level.first { $0.kind == .managed })
        #expect(managed.name == "macOS managed" && managed.bytes == 30 * gb)
        #expect(!managed.canDrill && managed.revealPath == nil)
        #expect(level.contains { $0.name == "private" })
    }

    @Test func bars() throws {
        let extra = (0..<6).map { dir("/d/Applications/Small \($0).app", own: gb) }
        let map = model(tree: tree(appsExtra: extra))
        let bars = map.bars(for: try tile(map, "area:apps"))
        #expect(bars.count == 6)
        #expect(bars.prefix(2).map(\.name) == ["A.app", "B.app"])
        // The gathered bar keeps the area's colour.
        #expect(bars.last == MapBar(name: "Other", bytes: 3 * gb, hasCleanable: false, colour: .apps))
        #expect(bars.allSatisfy { $0.colour == .apps })
        #expect(map.bars(for: try tile(map, "free")).isEmpty)
    }
}

@Suite struct MapCleanableTests {
    private func matched(_ path: String, _ bytes: Int64, rule: String = "r", inUse: InUseState = .free,
                         safety: SafetyLevel = .safe) -> MatchedItem {
        let rule = Rule(id: rule, name: rule, category: .developer, explain: "e", after: "a", safety: safety, stage: 1,
                        source: "test", match: .path(PathMatch(paths: ["~/x"])), action: RuleAction(preferred: .trash))
        let result = RuleMatchResult(ruleId: rule.id, path: path, kind: .folder, allocatedSize: bytes, fileCount: 1,
                                     newestModification: nil, fullyReadable: true)
        return MatchedItem(result: result, rule: rule, inUse: inUse)
    }

    @Test func cleanablePerTile() throws {
        let matches = MapModel.counted([
            matched("/Users/me/Library/Caches/com.google.Chrome", 6 * gb, rule: "chrome"),
            // The same path twice, and a path inside it: counted once.
            matched("/Users/me/Library/Caches/com.google.Chrome", 6 * gb, rule: "chrome-again"),
            matched("/Users/me/Library/Caches/com.google.Chrome/Default", 2 * gb, rule: "inner"),
            // In use and never: left out.
            matched("/Users/me/Library/Containers", 10 * gb, rule: "busy", inUse: .inUse([.appRunning(name: "Mail")])),
            matched("/Users/me/.vscode", 4 * gb, rule: "never", safety: .never),
            // Developer tools, inside ~/Library/Caches.
            matched("/Users/me/Library/Caches/Homebrew/downloads", 5 * gb, rule: "brew"),
            matched("/Users/me/Desktop/web/node_modules", 3 * gb, rule: "nm"),
        ])
        #expect(matches.count == 5)
        let map = model(matches)
        let library = try tile(map, "area:libraryAndAppData")
        #expect(library.cleanableBytes == 6 * gb)
        let caches = try #require(map.children(of: library).first { $0.name == "Caches" })
        #expect(caches.cleanableBytes == 6 * gb)
        #expect(try #require(map.children(of: library).first { $0.name == "Containers" }).cleanableBytes == 0)
        #expect(try tile(map, "area:developerTools").cleanableBytes == 5 * gb)
        #expect(try tile(map, "area:projects").cleanableBytes == 3 * gb)
        #expect(try tile(map, "area:apps").cleanableBytes == 0)
        #expect(try tile(map, "free").cleanableBytes == 0)
        #expect(map.largestRule(under: library) == "chrome")
        #expect(map.largestRule(under: try tile(map, "area:apps")) == nil)
        #expect(map.bars(for: library).first { $0.name == "Caches" }?.hasCleanable == true)
        #expect(map.cleanableTotal == 14 * gb)
    }

    /// Other matches (the age setting or "Clean anyway" changed them) change the cleanable figures, not the map.
    @Test func withMatchesChangesOnlyTheCleanableFigures() throws {
        let map = model(MapModel.counted([matched("/Users/me/Desktop/web/node_modules", 3 * gb, rule: "nm")]))
        #expect(try tile(map, "area:projects").cleanableBytes == 3 * gb)
        let none = map.withMatches([])
        #expect(try tile(none, "area:projects").cleanableBytes == 0 && none.cleanableTotal == 0)
        #expect(try tile(none, "area:projects").bytes == tile(map, "area:projects").bytes)
        #expect(none.bars(for: try tile(none, "area:projects")).allSatisfy { !$0.hasCleanable })
        let brew = none.withMatches(MapModel.counted([matched("/Users/me/Library/Caches/Homebrew/downloads", 5 * gb, rule: "brew")]))
        #expect(try tile(brew, "area:developerTools").cleanableBytes == 5 * gb && brew.cleanableTotal == 5 * gb)
        #expect(brew.largestRule(under: try tile(brew, "area:developerTools")) == "brew")
    }
}

@Suite struct MapColourTests {
    @Test func everyAreaHasItsColour() {
        let expected: [Area: MapColour] = [
            .apps: .apps, .projects: .projects, .userFiles: .files, .libraryAndAppData: .library,
            .developerTools: .developer, .creativeTools: .creative, .downloads: .downloads, .trash: .neutral,
            .otherUsers: .neutral, .systemAndMacOS: .neutral, .snapshots: .neutral, .free: .free,
        ]
        #expect(Set(expected.keys) == Set(Area.allCases))
        for area in Area.allCases {
            #expect(MapColour.of(area) == expected[area], "\(area)")
        }
        // Never purple or indigo: lavender means cleanable. Ink text on every colour fill (white is under 4.5:1 on
        // developer and creative), white only on the neutral fill.
        #expect(MapColour.allCases.filter(\.inkText) == [.developer, .projects, .apps, .library, .downloads, .files, .creative])
    }

    @Test func topLevelTiles() throws {
        let map = model()
        #expect(try tile(map, "area:apps").colour == .apps)
        #expect(try tile(map, "area:libraryAndAppData").colour == .library)
        #expect(try tile(map, "area:developerTools").colour == .developer)
        #expect(try tile(map, "area:projects").colour == .projects)
        #expect(try tile(map, "area:userFiles").colour == .files)
        #expect(try tile(map, "area:systemAndMacOS").colour == .neutral)
        #expect(try tile(map, "free").colour == .free)
    }

    @Test func childrenInheritTheirAreaColour() throws {
        let map = model()
        let library = try tile(map, "area:libraryAndAppData")
        let level = map.children(of: library)
        #expect(!level.isEmpty)
        #expect(level.allSatisfy { $0.colour == .library })
        // Deeper still: Caches' children.
        let caches = try #require(level.first { $0.name == "Caches" })
        #expect(!map.children(of: caches).isEmpty)
        #expect(map.children(of: caches).allSatisfy { $0.colour == .library })
        // Homebrew inside ~/Library/Caches belongs to Developer tools and is blue there.
        let developer = try tile(map, "area:developerTools")
        #expect(map.children(of: developer).allSatisfy { $0.colour == .developer })
        let projects = try tile(map, "area:projects")
        #expect(map.children(of: projects).allSatisfy { $0.colour == .projects })
    }

    @Test func otherAndMacOSManagedAreNeutral() throws {
        let extra = (0..<14).map { dir("/d/Applications/Tiny \($0).app", own: gb / 10) }
        let map = model(tree: tree(appsExtra: extra))
        let apps = try tile(map, "area:apps")
        let level = map.tiles(at: [apps])
        let other = try #require(level.first { $0.kind == .other })
        #expect(other.area == .apps)
        #expect(other.colour == .neutral)
        #expect(level.filter { $0.kind == .folder }.allSatisfy { $0.colour == .apps })

        var withUnmeasured = defaultOverview
        withUnmeasured.unmeasuredBytes = 30 * gb
        let system = try tile(model(overview: withUnmeasured), "area:systemAndMacOS")
        let managed = try #require(model(overview: withUnmeasured).children(of: system).first { $0.kind == .managed })
        #expect(managed.colour == .neutral)
    }

    @Test func bandHeight() {
        // The share of the inner height (tile minus 6 at top and bottom).
        #expect(MapModel.bandHeight(tileHeight: 312, bytes: 100, cleanableBytes: 50) == 150)
        #expect(MapModel.bandHeight(tileHeight: 298, bytes: 112_800, cleanableBytes: 14_200) == 36)
        // At least 34.
        #expect(MapModel.bandHeight(tileHeight: 316, bytes: 1_000, cleanableBytes: 1) == 34)
        // Never more than the inner height.
        #expect(MapModel.bandHeight(tileHeight: 100, bytes: 10, cleanableBytes: 20) == 88)
        // Hidden under 80 pt, and when nothing is cleanable.
        #expect(MapModel.bandHeight(tileHeight: 79.9, bytes: 100, cleanableBytes: 50) == nil)
        #expect(MapModel.bandHeight(tileHeight: 80, bytes: 100, cleanableBytes: 50) == 34)
        #expect(MapModel.bandHeight(tileHeight: 300, bytes: 100, cleanableBytes: 0) == nil)
    }

    @Test func shortNarrowTilesDropTheName() {
        #expect(!MapModel.showsName(CGSize(width: 138, height: 54)))
        #expect(MapModel.showsName(CGSize(width: 190, height: 54)))
        #expect(MapModel.showsName(CGSize(width: 138, height: 80)))
    }

    @Test func tooltipCarriesTheNameAndTheCleanablePart() throws {
        let map = model(MapModel.counted([]))
        let apps = try tile(map, "area:apps")
        #expect(apps.tooltip.hasPrefix("Apps\n"))
        var cleanable = apps
        cleanable.cleanableBytes = 14_200_000_000
        #expect(cleanable.tooltip.hasSuffix("\n80.0 GB\n14.2 GB cleanable"))
    }
}

@Suite struct MapNavigationTests {
    @Test func breadcrumbPushAndPop() throws {
        let map = model()
        var navigation = MapNavigation()
        navigation.selectDefault(map)
        #expect(navigation.selectionID == "area:apps")
        #expect(navigation.crumbs(map) == ["Macintosh HD", "All folders"])

        let library = try tile(map, "area:libraryAndAppData")
        // First click selects, a second click on the selected tile drills in.
        #expect(!navigation.drillsOnClick(library))
        navigation.select(library)
        #expect(navigation.drillsOnClick(library))
        navigation.drill(into: library, map)
        #expect(navigation.crumbs(map) == ["Macintosh HD", "All folders", "Library and app data"])
        #expect(navigation.selected(map)?.name == "Containers")

        let caches = try #require(navigation.tiles(map).first { $0.name == "Caches" })
        navigation.drill(into: caches, map)
        #expect(navigation.crumbs(map).last == "Caches")
        // A leaf is never drilled into.
        let chrome = try #require(navigation.tiles(map).first)
        navigation.select(chrome)
        #expect(!navigation.drillsOnClick(chrome))
        navigation.drill(into: chrome, map)
        #expect(navigation.path.count == 2)

        navigation.back()
        #expect(navigation.crumbs(map).last == "Library and app data")
        #expect(navigation.selectionID == caches.id)
        navigation.drill(into: caches, map)
        navigation.pop(to: 0)
        #expect(navigation.path.isEmpty)
        #expect(navigation.selectionID == library.id)
        navigation.back()
        #expect(navigation.path.isEmpty)
    }

    @Test func keepsThePathAfterARescan() throws {
        let map = model()
        var navigation = MapNavigation()
        let library = try tile(map, "area:libraryAndAppData")
        navigation.drill(into: library, map)
        let caches = try #require(navigation.tiles(map).first { $0.name == "Caches" })
        navigation.drill(into: caches, map)
        navigation.select(try #require(navigation.tiles(map).first))

        // Same folders, new sizes: the path stays, with fresh tiles.
        let bigger = tree(appsExtra: [dir("/d/Applications/C.app", own: 9 * gb)])
        let rescanned = model(tree: bigger, overview: overview([.apps: 89 * gb, .libraryAndAppData: 26 * gb,
                                                                .developerTools: 20 * gb, .systemAndMacOS: 41 * gb]))
        navigation.rebuild(rescanned)
        #expect(navigation.crumbs(rescanned) == ["Macintosh HD", "All folders", "Library and app data", "Caches"])
        #expect(navigation.selected(rescanned)?.name == "com.google.Chrome")

        // Caches is gone: its nearest parent that still exists, the largest tile there selected.
        let gone = model(tree: tree(keepCaches: false))
        navigation.rebuild(gone)
        #expect(navigation.crumbs(gone) == ["Macintosh HD", "All folders", "Library and app data"])
        #expect(navigation.selectionID == MapModel.defaultSelection(navigation.tiles(gone))?.id)
        #expect(navigation.selected(gone) != nil)
    }
}

/// Every way back up works from any depth, and nothing drills back in on its own.
@Suite struct MapGoingBackTests {
    /// /Applications/Deep.app with Contents (and Resources inside) and Info; without Contents after a rescan.
    private func deepMap(keepContents: Bool = true, extra: Int64 = 0) -> MapModel {
        let contents = dir("/d/Applications/Deep.app/Contents", own: 5 * gb, [
            dir("/d/Applications/Deep.app/Contents/Resources", own: 10 * gb, [dir("/d/Applications/Deep.app/Contents/Resources/x", own: gb)]),
        ])
        let deep = dir("/d/Applications/Deep.app", (keepContents ? [contents] : []) + [
            dir("/d/Applications/Deep.app/Info", own: 5 * gb + extra),
        ])
        return model(tree: tree(appsExtra: [deep]), overview: overview([.apps: 101 * gb + extra, .libraryAndAppData: 26 * gb,
                                                                         .developerTools: 20 * gb, .systemAndMacOS: 41 * gb]))
    }

    /// Apps › Deep.app › Contents: three levels below All folders.
    private func depthThree(_ map: MapModel) throws -> (MapNavigation, apps: MapTile, deep: MapTile, contents: MapTile) {
        var navigation = MapNavigation()
        navigation.selectDefault(map)
        let apps = try tile(map, "area:apps")
        navigation.drill(into: apps, map)
        let deep = try #require(navigation.tiles(map).first { $0.name == "Deep.app" })
        navigation.drill(into: deep, map)
        let contents = try #require(navigation.tiles(map).first { $0.name == "Contents" })
        navigation.drill(into: contents, map)
        #expect(navigation.path.count == 3)
        return (navigation, apps, deep, contents)
    }

    @Test func goBackByPathFromDepthThree() throws {
        let map = deepMap()
        var (navigation, apps, deep, _) = try depthThree(map)
        let crumbs = navigation.crumbList(map)
        #expect(crumbs.map(\.name) == ["Macintosh HD", "All folders", apps.name, "Deep.app", "Contents"])
        #expect(crumbs.map(\.depth) == [0, 0, 1, 2, 3])
        #expect(crumbs.map(\.isCurrent) == [false, false, false, false, true])

        // The area: two levels up at once, Deep.app selected.
        navigation.pop(to: crumbs[2].depth)
        #expect(navigation.path.map(\.id) == [apps.id])
        #expect(navigation.selectionID == deep.id)

        // Macintosh HD from depth three: straight to the top.
        var again = try depthThree(map).0
        again.pop(to: again.crumbList(map)[0].depth)
        #expect(again.path.isEmpty)
        #expect(again.crumbs(map) == ["Macintosh HD", "All folders"])
        #expect(again.selectionID == apps.id)
        // At the top the volume leads nowhere further, and nothing breaks.
        again.pop(to: 0)
        again.back()
        #expect(again.path.isEmpty)
    }

    @Test func goUpOneLevel() throws {
        let map = deepMap()
        var (navigation, apps, deep, contents) = try depthThree(map)
        navigation.back()
        #expect(navigation.path.map(\.id) == [apps.id, deep.id])
        #expect(navigation.selectionID == contents.id)
        navigation.back()
        navigation.back()
        #expect(navigation.path.isEmpty)
        #expect(navigation.selectionID == apps.id)
    }

    @Test func sidebarResetGoesToTheTop() throws {
        let map = deepMap()
        var navigation = try depthThree(map).0
        navigation.reset(map)
        #expect(navigation.path.isEmpty)
        #expect(navigation.selectionID == MapModel.defaultSelection(navigation.tiles(map))?.id)
        // Already at the top: stays there.
        navigation.reset(map)
        #expect(navigation.path.isEmpty)
    }

    @Test func levelKeptAcrossARebuild() throws {
        let map = deepMap()
        var (navigation, apps, deep, contents) = try depthThree(map)
        // A new map of the same folders with new sizes (a rescan, the age setting, Clean anyway, a new free figure).
        let rebuilt = deepMap(extra: 2 * gb)
        navigation.rebuild(rebuilt)
        #expect(navigation.path.map(\.id) == [apps.id, deep.id, contents.id])
        #expect(navigation.path[1].bytes == deep.bytes + 2 * gb)
        navigation.rebuild(rebuilt)
        #expect(navigation.path.count == 3)
        // After going back, a rebuild keeps the user up there too.
        navigation.pop(to: 0)
        navigation.rebuild(rebuilt)
        #expect(navigation.path.isEmpty)
        #expect(navigation.selectionID == apps.id)
    }

    @Test func parentFallbackWhenAFolderDisappears() throws {
        let map = deepMap()
        var (navigation, apps, deep, _) = try depthThree(map)
        // Contents is gone: Deep.app, the nearest parent that still exists.
        let gone = deepMap(keepContents: false)
        navigation.rebuild(gone)
        #expect(navigation.path.map(\.id) == [apps.id, deep.id])
        #expect(navigation.selected(gone)?.name == "Info")
        // Deep.app gone too: the area.
        let noDeep = model()
        navigation.rebuild(noDeep)
        #expect(navigation.path.map(\.id) == [apps.id])
        #expect(navigation.selected(noDeep) != nil)
    }

    @Test func noReentryIntoATileAfterGoingBack() throws {
        let map = deepMap()
        var (navigation, _, deep, contents) = try depthThree(map)
        navigation.back()
        // The folder just left is selected, but one click only picks it; a second click opens it.
        #expect(navigation.selectionID == contents.id)
        #expect(!navigation.drillsOnClick(contents))
        navigation.select(contents)
        #expect(navigation.drillsOnClick(contents))

        // The same after jumping up by the path.
        navigation.pop(to: 1)
        #expect(navigation.selectionID == deep.id)
        #expect(!navigation.drillsOnClick(deep))

        // A drill that started one level down (a zoom finishing after the user went back) does nothing.
        navigation.drill(into: contents, map)
        #expect(navigation.path.count == 1)

        // A new map never arms a tile.
        navigation.rebuild(deepMap())
        #expect(!navigation.drillsOnClick(deep))

        // Drilling in selects the largest tile without arming it.
        navigation.select(deep)
        navigation.drill(into: deep, map)
        let first = try #require(navigation.selected(map))
        #expect(first.name == "Contents")
        #expect(!navigation.drillsOnClick(first))
    }

    @Test func aZoomStartedBeforeALevelChangeIsOutOfDate() throws {
        let map = deepMap()
        var (navigation, apps, _, _) = try depthThree(map)
        // Every change of level moves the generation on, so a drill animation that started before it does nothing.
        var seen = navigation.generation
        func changed(_ navigation: MapNavigation) -> Bool {
            defer { seen = navigation.generation }
            return navigation.generation != seen
        }
        navigation.back()
        #expect(changed(navigation))
        navigation.reset(map)
        #expect(changed(navigation))
        // Picking a tile, or a new map that keeps the level, is not a change of level.
        navigation.select(apps)
        #expect(!changed(navigation))
        navigation.rebuild(deepMap(extra: gb))
        #expect(!changed(navigation))
        navigation.drill(into: apps, map)
        #expect(changed(navigation))
        // A new map that loses part of the path is.
        navigation.drill(into: try #require(navigation.tiles(map).first { $0.name == "Deep.app" }), map)
        navigation.drill(into: try #require(navigation.tiles(map).first { $0.name == "Contents" }), map)
        _ = changed(navigation)
        navigation.rebuild(deepMap(keepContents: false))
        #expect(changed(navigation))
        // The sidebar reset at the top is a change too: a zoom on the top level started before it stays undone.
        navigation.reset(map)
        _ = changed(navigation)
        navigation.reset(map)
        #expect(changed(navigation))
    }

    @Test func pathRowCollapsesButKeepsTheVolumeAndTheCurrentLevel() throws {
        let map = deepMap()
        let (navigation, apps, _, _) = try depthThree(map)
        let crumbs = navigation.crumbList(map)
        let middle = MapNavigation.collapse(crumbs, keepFirst: 2, keepLast: 2)
        #expect(middle.head.map(\.name) == ["Macintosh HD", "All folders"])
        #expect(middle.hidden.map(\.name) == [apps.name])
        #expect(middle.tail.map(\.name) == ["Deep.app", "Contents"])
        let tight = MapNavigation.collapse(crumbs, keepFirst: 1, keepLast: 1)
        #expect(tight.head.map(\.name) == ["Macintosh HD"])
        #expect(tight.hidden.map(\.depth) == [0, 1, 2])
        #expect(tight.tail.map(\.name) == ["Contents"])
        // Short paths are not collapsed.
        let top = MapNavigation().crumbList(map)
        #expect(MapNavigation.collapse(top, keepFirst: 1, keepLast: 1).head == top)
    }
}

@Suite struct BackGestureTests {
    @Test func twoFingerSwipeRightGoesBackOnce() {
        var swipe = BackGesture.SwipeTracker()
        let r1 = swipe.feed(phase: .began, deltaX: 10, deltaY: 1, naturalScrolling: true)
        #expect(!r1)
        let r2 = swipe.feed(phase: .changed, deltaX: 30, deltaY: 2, naturalScrolling: true)
        #expect(!r2)
        let r3 = swipe.feed(phase: .changed, deltaX: 30, deltaY: 0, naturalScrolling: true)
        #expect(r3)
        let r4 = swipe.feed(phase: .changed, deltaX: 80, deltaY: 0, naturalScrolling: true)
        #expect(!r4)  // once per gesture
        let r5 = swipe.feed(phase: .ended, deltaX: 0, deltaY: 0, naturalScrolling: true)
        #expect(!r5)
        // Without natural scrolling the deltas are the other way round.
        let r6 = swipe.feed(phase: .began, deltaX: -40, deltaY: 0, naturalScrolling: false)
        #expect(!r6)
        let r7 = swipe.feed(phase: .changed, deltaX: -40, deltaY: 0, naturalScrolling: false)
        #expect(r7)
    }

    @Test func aPauseInTheSwipeKeepsItGoing() {
        var swipe = BackGesture.SwipeTracker()
        let fingers = BackGesture.phase(began: false, continuing: true, ended: false)
        #expect(fingers == .changed)
        #expect(BackGesture.phase(began: true, continuing: false, ended: false) == .began)
        #expect(BackGesture.phase(began: false, continuing: false, ended: true) == .ended)
        #expect(BackGesture.phase(began: false, continuing: false, ended: false) == .other)
        let r1 = swipe.feed(phase: .began, deltaX: 30, deltaY: 0, naturalScrolling: true)
        // The fingers rest (a stationary event): still the same gesture.
        let r2 = swipe.feed(phase: fingers, deltaX: 0, deltaY: 0, naturalScrolling: true)
        let r3 = swipe.feed(phase: .changed, deltaX: 40, deltaY: 0, naturalScrolling: true)
        #expect(!r1)
        #expect(!r2)
        #expect(r3)
    }

    @Test func leftOrVerticalSwipesDoNothing() {
        var swipe = BackGesture.SwipeTracker()
        _ = swipe.feed(phase: .began, deltaX: -50, deltaY: 0, naturalScrolling: true)
        let r8 = swipe.feed(phase: .changed, deltaX: -50, deltaY: 0, naturalScrolling: true)
        #expect(!r8)
        _ = swipe.feed(phase: .began, deltaX: 40, deltaY: 60, naturalScrolling: true)
        let r9 = swipe.feed(phase: .changed, deltaX: 40, deltaY: 60, naturalScrolling: true)
        #expect(!r9)
        // Events outside a gesture (a mouse wheel) never count.
        var wheel = BackGesture.SwipeTracker()
        let r10 = wheel.feed(phase: .changed, deltaX: 500, deltaY: 0, naturalScrolling: true)
        #expect(!r10)
        #expect(BackGesture.mouseBackButton == 3)
        #expect(BackGesture.escapeKeyCode == 53)
    }
}
