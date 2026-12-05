// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuFixtures
@testable import UnunuScan

// Area assignment for the Space map, display texts and the standard locations.

@Test func areaAssignmentRootsMatchTheOverview() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-areas-\(UUID().uuidString)")
    defer { try? FixtureHome.remove(at: root) }
    let manifest = try FixtureHome.build(at: root)
    let tree = try await DirectoryWalker(options: OverviewBuilder.scanOptions()).scan(URL(fileURLWithPath: manifest.root)).root
    let context = OverviewContext(dataRoot: manifest.root, home: manifest.home, projectRoots: nil)

    let assignment = OverviewBuilder.areaAssignment(tree, context: context)
    // The same per-node areas the overview's sizes come from.
    #expect(assignment.areaOf == OverviewBuilder.assign(tree, context: context).areaOf)

    let h = manifest.home + "/"
    // A path map prefix is a container: the map shows its children.
    #expect(assignment.roots[.downloads] == [AreaAssignment.Root(path: h + "Downloads", isContainer: true)])
    #expect(assignment.roots[.userFiles]?.contains(AreaAssignment.Root(path: manifest.home, isContainer: true)) == true)
    let developer = try #require(assignment.roots[.developerTools])
    #expect(developer.contains(AreaAssignment.Root(path: h + ".npm", isContainer: true)))
    #expect(developer.contains(AreaAssignment.Root(path: h + "Library/Developer", isContainer: true)))
    // A project is found by a rule of its own: the map shows the project itself.
    let projects = try #require(assignment.roots[.projects])
    #expect(projects.contains(AreaAssignment.Root(path: h + "Desktop/projects/old-web", isContainer: false)))
    #expect(projects.allSatisfy { !$0.isContainer })

    for (area, roots) in assignment.roots {
        // Every root really is in its area, roots never nest inside each other, and they come largest first.
        #expect(roots.allSatisfy { assignment.areaOf[$0.path] == area }, "\(area)")
        for a in roots {
            for b in roots where a.path != b.path {
                #expect(!b.path.hasPrefix(a.path + "/"), "\(b.path) is inside \(a.path)")
            }
        }
        let sizes = roots.compactMap { tree.node(at: $0.path)?.allocatedSize }
        #expect(sizes.count == roots.count)
        #expect(sizes == sizes.sorted(by: >), "\(area)")
    }
}

@Test func wholeDiskContextUsesTheDataRoot() {
    let context = DiskScanner.context
    #expect(context.dataRoot == DiskScanner.dataRoot)
    #expect(context.home == DiskScanner.dataRoot + NSHomeDirectory())
    #expect(context.projectRoots == nil)
}

@Test func everyAreaHasItsOwnName() {
    let names = Area.allCases.map(\.displayName)
    #expect(names.allSatisfy { !$0.isEmpty })
    #expect(Set(names).count == names.count)
    #expect(Area.libraryAndAppData.displayName == "Library and app data")
    #expect(Area.systemAndMacOS.displayName == "System and macOS managed")
}

@Test func scanErrorTextsNameWhatFailed() {
    #expect(ScanError.rootNotFound("/x").description == "/x does not exist.")
    #expect(ScanError.rootNotADirectory("/x").description == "/x is not a directory.")
    #expect(VolumeError.unreadable("/v").description.contains("/v"))
    #expect(!VolumeError.notFound.description.isEmpty)
    #expect(SnapshotError.commandFailed(exitCode: 3, stderr: "boom").description.contains("3: boom"))
    #expect(!SnapshotError.timedOut.description.isEmpty)
    #expect(SnapshotError.toolMissing.description.contains("tmutil"))
}

@Test func standardCacheIsInTheAppSupportFolder() {
    let file = ScanCache.standard.fileURL
    #expect(file.lastPathComponent == ScanCache.fileName)
    #expect(file.deletingLastPathComponent().lastPathComponent == "Ununu")
    #expect(file.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "Application Support")
}
