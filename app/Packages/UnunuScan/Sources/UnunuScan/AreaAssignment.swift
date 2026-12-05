// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// Which area every retained node of a scan tree belongs to, and where each area starts. Read-only; the Space map
/// uses it to show an area's folders.
public struct AreaAssignment: Sendable, Equatable {
    /// One place an area starts: a node whose parent belongs to another area (the topmost ones only).
    public struct Root: Sendable, Equatable {
        public var path: String
        /// True for folders that only hold the area (a path map prefix, the home folder, the data root): the map
        /// shows their children. False for items found by a rule of their own (a project, a dot folder in the home
        /// folder, another user's folder): the map shows the item itself.
        public var isContainer: Bool

        public init(path: String, isContainer: Bool) {
            self.path = path
            self.isContainer = isContainer
        }
    }

    /// Area of every retained node, by path.
    public var areaOf: [String: Area]
    /// Topmost roots of each area, largest first. A root never lies inside another root of the same area.
    public var roots: [Area: [Root]]

    public init(areaOf: [String: Area], roots: [Area: [Root]]) {
        self.areaOf = areaOf
        self.roots = roots
    }
}

extension OverviewBuilder {
    /// The area of every node of `tree`, the same assignment the overview's sizes come from.
    public static func areaAssignment(_ tree: ScanNode, context: OverviewContext) -> AreaAssignment {
        let assignment = assign(tree, context: context)
        let prefixes = Set(AreaMap.rules.map { AreaMap.resolve($0.prefix, home: context.home, dataRoot: context.dataRoot) })
        var roots: [Area: [(root: AreaAssignment.Root, bytes: Int64)]] = [:]

        /// `open`: areas that already have a root on the path from the tree root.
        func visit(_ node: ScanNode, parentArea: Area?, open: Set<Area>) {
            guard let area = assignment.areaOf[node.path] else { return }
            var open = open
            if area != parentArea && !open.contains(area) {
                let container = node.path == context.dataRoot || node.path == context.home || prefixes.contains(node.path)
                roots[area, default: []].append((AreaAssignment.Root(path: node.path, isContainer: container), node.allocatedSize))
                open.insert(area)
            }
            for child in node.children { visit(child, parentArea: area, open: open) }
        }
        visit(tree, parentArea: nil, open: [])

        return AreaAssignment(areaOf: assignment.areaOf, roots: roots.mapValues { list in
            list.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.root.path < $1.root.path }.map(\.root)
        })
    }
}

extension DiskScanner {
    /// The context `scanWholeDisk` assigns areas with.
    public static var context: OverviewContext {
        OverviewContext(dataRoot: dataRoot, home: dataRoot + NSHomeDirectory(), projectRoots: nil)
    }
}
