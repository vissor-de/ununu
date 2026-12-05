// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

public struct OverviewContext: Sendable, Equatable {
    /// The scanned data root, "/System/Volumes/Data" for a whole-disk scan. "/" in AreaMap means this.
    public var dataRoot: String
    /// The home folder as it appears below `dataRoot`. "~" in AreaMap means this.
    public var home: String
    /// Absolute project roots. Nil means AreaMap.defaultProjectRoots below `home`.
    public var projectRoots: [String]?

    public init(dataRoot: String, home: String, projectRoots: [String]? = nil) {
        self.dataRoot = dataRoot
        self.home = home
        self.projectRoots = projectRoots
    }
}

/// Groups a scan into areas. Pure: no disk access.
public enum OverviewBuilder {
    /// Entries that make a folder a project.
    public static let projectMarkers: Set<String> = [
        ".git", "package.json", "Cargo.toml", "pyproject.toml", "Package.swift", "go.mod", "Gemfile",
        "pom.xml", "build.gradle", "build.gradle.kts", "composer.json",
    ]
    public static let projectMarkerSuffixes: Set<String> = [".xcodeproj"]
    /// A folder up to this many levels below a project root can be a project.
    public static let projectSearchDepth = 3
    public static let largestCount = 5

    /// Walker options for an overview scan.
    public static func scanOptions(retainDepth: Int = 7) -> ScanOptions {
        ScanOptions(retainDepth: retainDepth, markerFileNames: projectMarkers, markerSuffixes: projectMarkerSuffixes)
    }

    public static func build(scan: ScanResult, capacity: VolumeCapacity, snapshots: [LocalSnapshot],
                             context: OverviewContext, fullDiskAccess: FullDiskAccessStatus = .unknown) -> DiskOverview {
        let assignment = assign(scan.root, context: context)
        var bytes = assignment.bytes

        let scanned = scan.root.allocatedSize
        let unmeasured = max(0, capacity.usedBytes - scanned)
        let overcount = max(0, scanned - capacity.usedBytes)
        bytes[.systemAndMacOS, default: 0] += unmeasured

        let areas: [AreaUsage] = Area.allCases.compactMap { area in
            switch area {
            case .snapshots:
                return AreaUsage(area: .snapshots, bytes: nil, largest: [])
            case .free:
                return AreaUsage(area: .free, bytes: capacity.availableForImportantUsageBytes, largest: [])
            case .otherUsers where (bytes[.otherUsers] ?? 0) == 0:
                return nil
            default:
                return AreaUsage(area: area, bytes: bytes[area] ?? 0, largest: assignment.largest(area))
            }
        }

        return DiskOverview(
            areas: areas, capacity: capacity, snapshotCount: snapshots.count, scannedBytes: scanned,
            unmeasuredBytes: unmeasured, overcountBytes: overcount,
            partial: !scan.unreadablePaths.isEmpty || fullDiskAccess != .granted,
            unreadableCount: scan.unreadablePaths.count,
            scannedAt: capacity.readAt, duration: scan.duration, fullDiskAccess: fullDiskAccess)
    }

    // MARK: - Assignment

    struct Assignment {
        /// Area of every retained node, by path.
        var areaOf: [String: Area] = [:]
        /// Paths of retained nodes that are projects.
        var projects: Set<String> = []
        var bytes: [Area: Int64] = [:]
        var items: [(area: Area, path: String, bytes: Int64)] = []

        func largest(_ area: Area) -> [AreaItem] {
            items.filter { $0.area == area && $0.bytes > 0 }
                .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path }
                .prefix(OverviewBuilder.largestCount)
                .map { AreaItem(path: $0.path, bytes: $0.bytes) }
        }
    }

    /// Walks the retained tree once and gives every node's own bytes to its area.
    static func assign(_ root: ScanNode, context: OverviewContext) -> Assignment {
        let home = context.home
        let dataRoot = context.dataRoot
        let rules = AreaMap.rules
            .map { (path: AreaMap.resolve($0.prefix, home: home, dataRoot: dataRoot), area: $0.area) }
            .sorted { $0.path.count > $1.path.count }
        let projectRoots = Set((context.projectRoots ?? AreaMap.defaultProjectRoots)
            .map { AreaMap.resolve($0, home: home, dataRoot: dataRoot) })
        let usersFolder = AreaMap.resolve("/Users", home: home, dataRoot: dataRoot)
        let sharedFolder = AreaMap.resolve("/Users/Shared", home: home, dataRoot: dataRoot)

        var result = Assignment()

        func parentPath(_ path: String) -> String { (path as NSString).deletingLastPathComponent }

        func area(of node: ScanNode, parentArea: Area, isProject: Bool, insideProject: Bool) -> Area {
            if node.path == home { return .userFiles }
            if let rule = rules.first(where: { AreaMap.path(node.path, isWithin: $0.path) }) { return rule.area }
            let parent = parentPath(node.path)
            if parent == home && node.name.hasPrefix(".") { return .libraryAndAppData }
            if parent == usersFolder && node.path != home && node.path != sharedFolder { return .otherUsers }
            if isProject || insideProject { return .projects }
            return parentArea
        }

        /// - levelBelowProjectRoot: distance to the nearest project root above, if any.
        /// - openItems: the item each area currently has on the path from the root.
        func visit(_ node: ScanNode, parentArea: Area, insideProject: Bool, levelBelowProjectRoot: Int?,
                   currentItem: Int?, openItems: [Area: Int]) {
            let level: Int? = projectRoots.contains(node.path) ? 0 : levelBelowProjectRoot.map { $0 + 1 }
            let hasMarker = !node.markers.isDisjoint(with: projectMarkers)
                || !node.markers.isDisjoint(with: projectMarkerSuffixes)
            let isProject = !insideProject && (level.map { (1...projectSearchDepth).contains($0) } ?? false) && hasMarker
            if isProject { result.projects.insert(node.path) }

            let nodeArea = area(of: node, parentArea: parentArea, isProject: isProject, insideProject: insideProject)
            result.areaOf[node.path] = nodeArea

            // The data root and the home folder are containers: their children start their own items.
            var item: Int?
            var open = openItems
            if node.path != dataRoot && node.path != home {
                if nodeArea == parentArea, let current = currentItem {
                    item = current
                } else if let ancestor = openItems[nodeArea] {
                    item = ancestor
                } else {
                    result.items.append((nodeArea, node.path, 0))
                    item = result.items.count - 1
                    open[nodeArea] = item
                }
            }

            let own = node.allocatedSize - node.children.reduce(0) { $0 + $1.allocatedSize }
            result.bytes[nodeArea, default: 0] += own
            if let item { result.items[item].bytes += own }

            for child in node.children {
                visit(child, parentArea: nodeArea, insideProject: insideProject || isProject,
                      levelBelowProjectRoot: level, currentItem: item, openItems: open)
            }
        }

        visit(root, parentArea: .systemAndMacOS, insideProject: false, levelBelowProjectRoot: nil,
              currentItem: nil, openItems: [:])
        return result
    }
}
