// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import os
import Testing
import UnunuFixtures
@testable import UnunuScan

// MARK: - Helpers

private func freshFolder(_ prefix: String = "ununu-scan-test") -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

/// Builds a fixture in a fresh temp folder and always removes it afterwards.
private func withFixture(_ body: (FixtureManifest) async throws -> Void) async throws {
    let root = freshFolder()
    defer { try? FixtureHome.remove(at: root) }
    let manifest = try FixtureHome.build(at: root)
    try await body(manifest)
}

private func scan(_ path: String, _ options: ScanOptions = ScanOptions()) async throws -> ScanResult {
    try await DirectoryWalker(options: options).scan(URL(fileURLWithPath: path))
}

/// Independent reference: FileManager.enumerator with totalFileAllocatedSizeKey.
/// Skips symlinks, does not descend into unreadable folders, and counts each (st_dev, st_ino) once.
private func referenceTotal(_ path: String) -> Int64 {
    let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey]
    guard let enumerator = FileManager.default.enumerator(
        at: URL(fileURLWithPath: path), includingPropertiesForKeys: keys, options: [],
        errorHandler: { _, _ in true })
    else { return 0 }
    var total: Int64 = 0
    var seen = Set<String>()
    for case let url as URL in enumerator {
        guard let values = try? url.resourceValues(forKeys: Set(keys)),
              values.isSymbolicLink != true, values.isRegularFile == true
        else { continue }
        var st = stat()
        guard lstat(url.path, &st) == 0, seen.insert("\(st.st_dev):\(st.st_ino)").inserted else { continue }
        total += Int64(values.totalFileAllocatedSize ?? 0)
    }
    return total
}

private let pnpmBytes: Int64 = 30 * 131_072

private func allNodes(_ node: ScanNode) -> [ScanNode] {
    [node] + node.children.flatMap(allNodes)
}

private func depth(of node: ScanNode, below root: ScanNode) -> Int {
    node.path == root.path ? 0 : node.path.dropFirst(root.path.count).split(separator: "/").count
}

@discardableResult
private func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: tool)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

extension Tag {
    /// Uses real system tools (hdiutil, tmutil) or reads this Mac's real state (volumes, Full Disk Access).
    @Tag static var system: Self
}

extension Trait where Self == ConditionTrait {
    /// Goes with every `.tags(.system)`. `swift test` cannot filter by tag, so the tag marks the test and this leaves it
    /// out when UNUNU_SKIP_SYSTEM_TESTS=1, as CI sets it (CONTRIBUTING.md "Tests"). Without the variable it runs.
    static var unlessSystemSkipped: Self {
        .disabled(if: ProcessInfo.processInfo.environment["UNUNU_SKIP_SYSTEM_TESTS"] == "1",
                  "a .system test, and UNUNU_SKIP_SYSTEM_TESTS=1")
    }
}

// MARK: - Tests

/// Tests that create and attach disk images. hdiutil fails when two of them run at once, so they run one by one.
@Suite(.serialized, .tags(.system), .unlessSystemSkipped) struct DiskImageTests {}

@Test func totalMatchesReferenceWalker() async throws {
    try await withFixture { manifest in
        let result = try await scan(manifest.home)
        #expect(result.root.allocatedSize == referenceTotal(manifest.home))
        #expect(result.root.allocatedSize > 50_000_000)
    }
}

@Test func hardLinksAreCountedAtCanonicalLocation() async throws {
    try await withFixture { manifest in
        let root = try await scan(manifest.home).root
        let app = try #require(root.node(at: manifest.home + "/Desktop/projects/pnpm-app/node_modules"))
        let store = try #require(root.node(at: manifest.home + "/Library/pnpm/store/v10/files"))
        // The store files sit at depth 6, the links at depth 8: the store is canonical.
        #expect(store.allocatedSize == pnpmBytes)
        #expect(store.sharedElsewhereBytes == 0)
        #expect(app.allocatedSize == 0)
        #expect(app.sharedElsewhereBytes == 3_932_160)
        #expect(root.sharedElsewhereBytes == 3_932_160)
    }
}

@Test func hardLinkSavingsOnFixture() async throws {
    try await withFixture { manifest in
        let result = try await scan(manifest.home)
        #expect(result.hardLinkSavings == 3_932_160)
    }
}

@Test func linksWithOtherNamesOutsideTheScanAreCountedOnce() async throws {
    try await withFixture { manifest in
        let app = try await scan(manifest.home + "/Desktop/projects/pnpm-app").root
        #expect(app.allocatedSize == pnpmBytes + 4096, "30 links counted once inside, plus package.json")
        #expect(app.sharedElsewhereBytes == 0)
    }
}

@Test func sparseFileCountsAtAllocatedSize() async throws {
    try await withFixture { manifest in
        let root = try await scan(manifest.home).root
        #expect(root.allocatedSize < 100_000_000, "the 1 GB sparse file must not count at its logical size")
        let caches = try #require(root.node(at: manifest.home + "/Library/Caches"))
        let sparse = try URL(fileURLWithPath: manifest.home + "/Library/Caches/sparse.bin")
            .resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize ?? -1
        #expect(sparse > 0 && sparse < 1024 * 1024)
        let otherCaches = caches.children.reduce(Int64(0)) { $0 + $1.allocatedSize }
        #expect(caches.allocatedSize == otherCaches + Int64(sparse))
    }
}

@Test func lockedFolderMarksAncestorsUnreadable() async throws {
    try await withFixture { manifest in
        let result = try await scan(manifest.home)
        let lockedPath = manifest.home + "/Library/Locked"
        let locked = try #require(result.root.node(at: lockedPath))
        let library = try #require(result.root.node(at: manifest.home + "/Library"))
        #expect(!locked.fullyReadable)
        #expect(!library.fullyReadable)
        #expect(!result.root.fullyReadable)
        #expect(result.unreadablePaths.contains(lockedPath))
        let documents = try #require(result.root.node(at: manifest.home + "/Documents"))
        #expect(documents.fullyReadable)
    }
}

@Test func symlinksAreNotFollowed() async throws {
    try await withFixture { manifest in
        let root = try await scan(manifest.home).root
        let desktop = try #require(root.node(at: manifest.home + "/Desktop"))
        #expect(desktop.allocatedSize + desktop.sharedElsewhereBytes == referenceTotal(manifest.home + "/Desktop"))
        #expect(!desktop.children.contains { $0.name == "link-to-documents" })

        let documents = try #require(root.node(at: manifest.home + "/Documents"))
        #expect(documents.allocatedSize > 0)
        // Desktop holds only project files, which the manifest lists exactly.
        let projectBytes = manifest.items
            .filter { ["old-web", "old-web-next", "old-web-package-json", "protected-source",
                       "fresh-web", "fresh-web-package-json", "rusty", "rusty-cargo-toml",
                       "orphan-target", "notes-modules", "py-venv", "py-tool-pyproject",
                       "pnpm-app", "pnpm-app-package-json"].contains($0.key) }
            .reduce(Int64(0)) { $0 + $1.logicalBytes }
        // The pnpm-app links are counted at the store in Library, so Desktop shares them.
        #expect(desktop.allocatedSize == projectBytes - pnpmBytes)
        #expect(desktop.sharedElsewhereBytes == pnpmBytes)
    }
}

@Test func newestModificationDates() async throws {
    try await withFixture { manifest in
        let root = try await scan(manifest.home).root
        let day: TimeInterval = 86_400
        let old = try #require(root.node(at: manifest.home + "/Desktop/projects/old-web/node_modules")?.newestModification)
        let projects = try #require(root.node(at: manifest.home + "/Desktop/projects")?.newestModification)
        #expect(Date().timeIntervalSince(old) >= 59 * day)
        #expect(Date().timeIntervalSince(projects) <= 3 * day)
    }
}

@Test func retainDepthLimitsTreeButNotTotals() async throws {
    try await withFixture { manifest in
        let full = try await scan(manifest.home).root
        let shallow = try await scan(manifest.home, ScanOptions(retainDepth: 2)).root
        #expect(shallow.allocatedSize == full.allocatedSize)
        #expect(shallow.fileCount == full.fileCount)
        #expect(shallow.directoryCount == full.directoryCount)
        let deepest = allNodes(shallow).map { depth(of: $0, below: shallow) }.max() ?? 0
        #expect(deepest == 2)
        #expect(allNodes(full).map { depth(of: $0, below: full) }.max() ?? 0 > 2)
        // Depth-2 nodes still carry their full subtree size.
        let library = try #require(shallow.node(at: manifest.home + "/Library/Caches"))
        #expect(library.children.isEmpty)
        #expect(library.allocatedSize == full.node(at: manifest.home + "/Library/Caches")?.allocatedSize)
    }
}

@Test func collapsedPathKeepsSizeButNoChildren() async throws {
    try await withFixture { manifest in
        let path = manifest.home + "/Desktop/projects/old-web/node_modules"
        let full = try #require(try await scan(manifest.home).root.node(at: path))
        let collapsedRoot = try await scan(manifest.home, ScanOptions(collapsedPaths: [path])).root
        let collapsed = try #require(collapsedRoot.node(at: path))
        #expect(!full.children.isEmpty)
        #expect(collapsed.children.isEmpty)
        #expect(collapsed.allocatedSize == full.allocatedSize)
        #expect(collapsed.fileCount == full.fileCount)
        #expect(collapsed.allocatedSize == 40 * 64 * 1024)
    }
}

@Test func cancellationThrows() async throws {
    try await withFixture { manifest in
        let walker = DirectoryWalker()
        let home = URL(fileURLWithPath: manifest.home)
        let task = Task { try await walker.scan(home) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

@Test func cancellationMidWalkStopsAllWorkers() async throws {
    try await withFixture { manifest in
        // 200 ms per directory (about 11 s for the whole fixture on 4 workers) keeps the walk running long enough to
        // cancel it in the middle even on a busy machine; each worker exits after at most one pause.
        let hooks = WalkHooks(pauseMicroseconds: 200_000)
        let walker = DirectoryWalker(options: ScanOptions(maxConcurrency: 4))
        let home = URL(fileURLWithPath: manifest.home)
        let task = Task { try await walker.scan(home, progress: nil, hooks: hooks) }

        let deadline = Date().addingTimeInterval(5)
        while hooks.started < 4 && Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        // All four workers are inside the walk now; it cannot have ended, since the pauses alone take seconds.
        try #require(hooks.started == 4)
        task.cancel()

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(hooks.running == 0, "every worker thread has exited")
    }
}

extension DiskImageTests {
    @Test(.enabled(if: FileManager.default.fileExists(atPath: "/usr/bin/hdiutil")))
    func otherVolumesAreSkipped() async throws {
        let fm = FileManager.default
        let root = freshFolder()
        defer { try? FixtureHome.remove(at: root) }
        let imageFolder = freshFolder("ununu-scan-image")
        defer { try? fm.removeItem(at: imageFolder) }

        let manifest = try FixtureHome.build(at: root)
        let mountPoint = manifest.home + "/Volumes/ExtraDisk"
        try fm.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
        let before = try await scan(manifest.home)
        #expect(before.skippedMountPoints.isEmpty)

        try fm.createDirectory(at: imageFolder, withIntermediateDirectories: true)
        let image = imageFolder.appendingPathComponent("extra.dmg").path
        try #require(try run("/usr/bin/hdiutil", ["create", "-size", "20m", "-fs", "APFS", "-volname", "ExtraDisk", "-quiet", image]) == 0)
        try #require(try run("/usr/bin/hdiutil", ["attach", image, "-mountpoint", mountPoint, "-nobrowse", "-noautoopen", "-quiet"]) == 0)
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mountPoint, "-force", "-quiet"]) }

        try Data(repeating: 7, count: 1024 * 1024).write(to: URL(fileURLWithPath: mountPoint + "/one-megabyte.bin"))

        let after = try await scan(manifest.home)
        #expect(after.skippedMountPoints == [mountPoint])
        #expect(after.root.allocatedSize == before.root.allocatedSize)

        let crossing = try await scan(manifest.home, ScanOptions(stayOnVolume: false))
        #expect(crossing.root.allocatedSize >= before.root.allocatedSize + 1024 * 1024)
    }
}

@Test func everyConcurrencyGivesTheSameTree() async throws {
    try await withFixture { manifest in
        let reference = try await scan(manifest.home, ScanOptions(maxConcurrency: 1))
        for n in [2, 4, 8, nil] as [Int?] {
            let other = try await scan(manifest.home, ScanOptions(maxConcurrency: n))
            #expect(other.root == reference.root, "maxConcurrency \(String(describing: n))")
            #expect(other.unreadablePaths == reference.unreadablePaths)
            #expect(other.skippedMountPoints == reference.skippedMountPoints)
            #expect(other.hardLinkSavings == reference.hardLinkSavings)
        }
    }
}

@Test func wideAndDeepTree() async throws {
    let fm = FileManager.default
    let root = freshFolder("ununu-scan-wide")
    defer { try? fm.removeItem(at: root) }
    let top = root.appendingPathComponent("top")
    for d in 0..<200 {
        let folder = top.appendingPathComponent(String(format: "sub-%03d", d))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for f in 0..<20 {
            try Data(repeating: UInt8(f), count: 100 + f).write(to: folder.appendingPathComponent("file-\(f).txt"))
        }
    }

    let result = try await scan(root.path, ScanOptions(maxConcurrency: 8))
    let topNode = try #require(result.root.node(at: top.path))
    #expect(result.root.allocatedSize == referenceTotal(root.path))
    #expect(result.root.allocatedSize > 0)
    #expect(topNode.allocatedSize == result.root.allocatedSize)
    #expect(topNode.fileCount == 4000)
    #expect(topNode.directoryCount == 200)
    #expect(topNode.children.count == 200)
    #expect(topNode.children.allSatisfy { $0.fileCount == 20 && $0.allocatedSize == topNode.children[0].allocatedSize })
    #expect(result.hardLinkSavings == 0)
}

@Test func progressIsThrottled() async throws {
    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var times: [UInt64] = []
    }
    try await withFixture { manifest in
        let box = Box()
        _ = try await DirectoryWalker().scan(URL(fileURLWithPath: manifest.home)) { _ in
            box.lock.lock()
            box.times.append(DispatchTime.now().uptimeNanoseconds)
            box.lock.unlock()
        }
        let gaps = zip(box.times.dropFirst(), box.times).map { $0 &- $1 }
        #expect(gaps.allSatisfy { $0 >= 240_000_000 })
    }
}

@Test func rootErrors() async throws {
    await #expect(throws: ScanError.self) { try await scan("/nonexistent-\(UUID().uuidString)") }
    try await withFixture { manifest in
        await #expect(throws: ScanError.self) { try await scan(manifest.home + "/Downloads/Setup.pkg") }
    }
}

// MARK: - Volume capacity

@Test(.tags(.system), .unlessSystemSkipped) func capacityOfTemporaryDirectory() throws {
    let c = try Volumes.capacity(for: FileManager.default.temporaryDirectory)
    #expect(c.totalBytes > 0)
    #expect(c.availableBytes <= c.totalBytes)
    #expect(c.availableForImportantUsageBytes >= c.availableBytes)
    #expect(c.purgeableBytes >= 0)
    #expect(c.usedBytes == c.totalBytes - c.availableForImportantUsageBytes)
    #expect(c.fileSystem == "apfs")
    #expect(!c.mountPoint.isEmpty)
}

extension DiskImageTests {
    @Test(.enabled(if: FileManager.default.fileExists(atPath: "/usr/bin/hdiutil")))
    func capacityOnDiskImage() throws {
        let fm = FileManager.default
        let folder = freshFolder("ununu-capacity-image")
        defer { try? fm.removeItem(at: folder) }
        let mountPoint = folder.appendingPathComponent("mnt")
        try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)

        let image = folder.appendingPathComponent("capacity.dmg").path
        // 50 MB = 50,000,000 bytes. hdiutil's "m" means MiB, so ask for 48,828 KiB (49,999,872 bytes).
        try #require(try run("/usr/bin/hdiutil", ["create", "-size", "48828k", "-fs", "APFS", "-volname", "UnunuCapacity", "-quiet", image]) == 0)
        try #require(try run("/usr/bin/hdiutil", ["attach", image, "-mountpoint", mountPoint.path, "-nobrowse", "-noautoopen", "-quiet"]) == 0)
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-force", "-quiet"]) }

        let before = try Volumes.capacity(for: mountPoint)
        #expect(before.totalBytes > 40_000_000 && before.totalBytes < 50_000_000)
        #expect(before.volumeName == "UnunuCapacity")

        // Random bytes, so nothing can be compressed away.
        var generator = SystemRandomNumberGenerator()
        let data = Data((0..<(10 * 1024 * 1024 / 8)).flatMap { _ in withUnsafeBytes(of: generator.next() as UInt64) { Array($0) } })
        let file = mountPoint.appendingPathComponent("ten-megabytes.bin")
        try data.write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.synchronize()
        try handle.close()

        let after = try Volumes.capacity(for: mountPoint)
        #expect(before.availableBytes - after.availableBytes >= 9_000_000)
    }
}

@Test func capacityOfMissingPathThrows() {
    #expect(throws: VolumeError.notFound) {
        try Volumes.capacity(for: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
    }
}

// MARK: - Snapshots

@Test func parserEmpty() {
    #expect(Snapshots.parseTmutilOutput("Snapshots for disk /:\n").isEmpty)
    #expect(Snapshots.parseTmutilOutput("").isEmpty)
}

@Test func parserMixed() {
    let text = """
    Snapshots for disk /:
    com.apple.TimeMachine.2026-12-01-101500.local
    com.apple.os.update-ABC123
    com.apple.TimeMachine.2026-12-03-090000.local

    Something went wrong
    com.apple.TimeMachine.2026-11-28-230000.local

    """
    let snapshots = Snapshots.parseTmutilOutput(text)
    #expect(snapshots.map(\.name) == [
        "com.apple.TimeMachine.2026-12-03-090000.local",
        "com.apple.TimeMachine.2026-12-01-101500.local",
        "com.apple.TimeMachine.2026-11-28-230000.local",
        "com.apple.os.update-ABC123",
    ])
    #expect(snapshots.prefix(3).allSatisfy { $0.kind == .timeMachine && $0.date != nil })
    #expect(snapshots.last?.kind == .other)
    #expect(snapshots.last?.date == nil)
}

@Test func parserDate() throws {
    let snapshot = try #require(Snapshots.parseTmutilOutput("com.apple.TimeMachine.2026-12-01-101500.local").first)
    let expected = DateComponents(calendar: Calendar.current, timeZone: .current,
                                  year: 2026, month: 12, day: 1, hour: 10, minute: 15, second: 0).date
    #expect(snapshot.date == expected)
}

@Test(.tags(.system), .unlessSystemSkipped) func liveSnapshotList() async throws {
    let started = Date()
    do {
        let snapshots = try await Snapshots.listLocal()
        #expect(snapshots.allSatisfy { !$0.name.isEmpty })
    } catch let error as SnapshotError {
        switch error {
        case .commandFailed: break
        default: Issue.record("unexpected error: \(error)")
        }
    }
    #expect(Date().timeIntervalSince(started) < 11)
}

// MARK: - Overview

/// Scans the whole fixture root (as the data root) with the overview options.
private func overviewScan(_ manifest: FixtureManifest) async throws -> ScanResult {
    try await DirectoryWalker(options: OverviewBuilder.scanOptions()).scan(URL(fileURLWithPath: manifest.root))
}

private func overviewContext(_ manifest: FixtureManifest) -> OverviewContext {
    OverviewContext(dataRoot: manifest.root, home: manifest.home, projectRoots: nil)
}

private func testCapacity(used: Int64) -> VolumeCapacity {
    VolumeCapacity(path: "/", mountPoint: "/", volumeName: "Test", fileSystem: "apfs",
                   totalBytes: used + 100_000_000_000, availableBytes: 90_000_000_000,
                   availableForImportantUsageBytes: 100_000_000_000, availableForOpportunisticUsageBytes: 80_000_000_000,
                   purgeableBytes: 10_000_000_000, usedBytes: used, readAt: Date())
}

private func makeFile(_ path: String, size: Int) throws {
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(repeating: 1, count: size).write(to: URL(fileURLWithPath: path))
}

@Test func overviewAreasAddUpToUsed() async throws {
    try await withFixture { manifest in
        let scan = try await overviewScan(manifest)
        let used = scan.root.allocatedSize + 1_000_000_000
        let overview = OverviewBuilder.build(scan: scan, capacity: testCapacity(used: used), snapshots: [],
                                             context: overviewContext(manifest))
        let sum = overview.areas.filter { $0.area != .snapshots && $0.area != .free }.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
        #expect(sum == used)
        #expect(overview.unmeasuredBytes == 1_000_000_000)
        #expect(overview.overcountBytes == 0)
        #expect(try #require(overview.usage(.systemAndMacOS)?.bytes) >= 1_000_000_000)
        #expect(overview.usage(.snapshots)?.bytes == nil)
        #expect(overview.usage(.free)?.bytes == 100_000_000_000)
        #expect(overview.areas.map(\.area) == Area.allCases.filter { $0 != .otherUsers })
        #expect(overview.partial)
        #expect(overview.unreadableCount == scan.unreadablePaths.count)

        // Largest items: at most 5, never a node and its own descendant.
        for usage in overview.areas {
            #expect(usage.largest.count <= 5)
            for a in usage.largest {
                for b in usage.largest where a.path != b.path {
                    #expect(!b.path.hasPrefix(a.path + "/"), "\(b.path) is inside \(a.path)")
                }
            }
        }
    }
}

@Test func overviewDownloads() async throws {
    try await withFixture { manifest in
        let scan = try await overviewScan(manifest)
        let overview = OverviewBuilder.build(scan: scan, capacity: testCapacity(used: scan.root.allocatedSize),
                                             snapshots: [], context: overviewContext(manifest))
        let files = ["old-dmg", "old-pkg", "new-dmg", "old-video"].compactMap { manifest.item($0)?.logicalBytes }
        #expect(files.count == 4)
        #expect(overview.usage(.downloads)?.bytes == files.reduce(0, +))
        #expect(overview.usage(.downloads)?.bytes == Int64(8 * 1024 * 1024))
    }
}

@Test func overviewProjects() async throws {
    try await withFixture { manifest in
        let assignment = OverviewBuilder.assign(try await overviewScan(manifest).root, context: overviewContext(manifest))
        let p = manifest.home + "/Desktop/projects/"
        for name in ["old-web", "fresh-web", "rusty", "py-tool", "pnpm-app"] {
            #expect(assignment.projects.contains(p + name), "\(name) should be a project")
            #expect(assignment.areaOf[p + name] == .projects)
        }
        #expect(assignment.areaOf[p + "old-web/node_modules"] == .projects)
        #expect(!assignment.projects.contains(p + "orphan-target"))
        #expect(assignment.areaOf[p + "orphan-target"] == .userFiles)
        #expect(assignment.areaOf[manifest.home + "/Desktop/notes"] == .userFiles)
        #expect(assignment.areaOf[manifest.home + "/Desktop"] == .userFiles)
    }
}

@Test func overviewDeveloperCreativeAppsLibrary() async throws {
    try await withFixture { manifest in
        let assignment = OverviewBuilder.assign(try await overviewScan(manifest).root, context: overviewContext(manifest))
        let h = manifest.home + "/"
        let expected: [(String, Area)] = [
            (".npm", .developerTools), (".gradle", .developerTools), ("Library/Developer", .developerTools),
            ("Library/pnpm", .developerTools), ("Library/Caches/Homebrew", .developerTools),
            ("Library/Application Support/Maxon", .creativeTools), ("Library/Application Support/Redshift", .creativeTools),
            ("Library/Application Support/Autodesk", .creativeTools), ("Library/Application Support/Figma", .creativeTools),
            ("Library/Caches/com.redshift3d.redshift", .creativeTools),
            ("Applications/Figma.app", .apps),
            ("Library/Logs", .libraryAndAppData), ("Library/Caches/Google", .libraryAndAppData),
            ("Library/Caches", .libraryAndAppData), ("Library", .libraryAndAppData),
            ("Documents", .userFiles), ("Downloads", .downloads),
        ]
        for (path, area) in expected {
            #expect(assignment.areaOf[h + path] == area, "\(path) should be \(area)")
        }
    }
}

@Test func overviewPrefixMatchesWholeComponents() async throws {
    try await withFixture { manifest in
        try makeFile(manifest.home + "/.npmrc-backup/settings", size: 4096)
        let assignment = OverviewBuilder.assign(try await overviewScan(manifest).root, context: overviewContext(manifest))
        #expect(assignment.areaOf[manifest.home + "/.npmrc-backup"] == .libraryAndAppData)
        #expect(assignment.areaOf[manifest.home + "/.npm"] == .developerTools)
    }
}

@Test func overviewOvercount() async throws {
    try await withFixture { manifest in
        let scan = try await overviewScan(manifest)
        let overview = OverviewBuilder.build(scan: scan, capacity: testCapacity(used: scan.root.allocatedSize - 500_000_000),
                                             snapshots: [], context: overviewContext(manifest))
        #expect(overview.overcountBytes == 500_000_000)
        #expect(overview.unmeasuredBytes == 0)
    }
}

@Test func overviewOtherUsers() async throws {
    try await withFixture { manifest in
        let without = OverviewBuilder.build(scan: try await overviewScan(manifest), capacity: testCapacity(used: 1),
                                            snapshots: [], context: overviewContext(manifest))
        #expect(without.usage(.otherUsers) == nil)

        try makeFile(manifest.root + "/Users/someone/file", size: 64 * 1024)
        try makeFile(manifest.root + "/Users/Shared/shared-file", size: 4096)
        let scan = try await overviewScan(manifest)
        let with = OverviewBuilder.build(scan: scan, capacity: testCapacity(used: scan.root.allocatedSize),
                                         snapshots: [], context: overviewContext(manifest))
        #expect(with.usage(.otherUsers)?.bytes == Int64(64 * 1024))
        #expect(with.usage(.otherUsers)?.largest == [AreaItem(path: manifest.root + "/Users/someone", bytes: 64 * 1024)])
    }
}

@Test func walkerRecordsMarkers() async throws {
    try await withFixture { manifest in
        let ios = manifest.home + "/Desktop/projects/ios-app"
        try makeFile(ios + "/Demo.xcodeproj/project.pbxproj", size: 4096)
        let result = try await overviewScan(manifest)
        #expect(result.root.node(at: manifest.home + "/Desktop/projects/old-web")?.markers == ["package.json"])
        #expect(result.root.node(at: ios)?.markers == [".xcodeproj"])
        #expect(result.root.node(at: manifest.home + "/Desktop/notes")?.markers == [])
        #expect(OverviewBuilder.assign(result.root, context: overviewContext(manifest)).projects.contains(ios))

        // Without marker options nothing is recorded.
        let plain = try await scan(manifest.home)
        #expect(plain.root.node(at: manifest.home + "/Desktop/projects/old-web")?.markers == [])
    }
}

// MARK: - Simulator runtimes and pruning

@Test func simulatorRuntimesAreDeveloperTools() async throws {
    try await withFixture { manifest in
        let runtimes = manifest.root + "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime"
        let beforeScan = try await overviewScan(manifest)
        let before = OverviewBuilder.build(scan: beforeScan, capacity: testCapacity(used: beforeScan.root.allocatedSize),
                                           snapshots: [], context: overviewContext(manifest))
        try makeFile(runtimes + "/test.asset/data", size: 1024 * 1024)
        let scan = try await overviewScan(manifest)
        let assignment = OverviewBuilder.assign(scan.root, context: overviewContext(manifest))
        #expect(assignment.areaOf[runtimes] == .developerTools)
        #expect(assignment.areaOf[runtimes + "/test.asset"] == .developerTools)
        #expect(assignment.areaOf[manifest.root + "/System/Library/AssetsV2"] == .systemAndMacOS)

        let overview = OverviewBuilder.build(scan: scan, capacity: testCapacity(used: scan.root.allocatedSize),
                                             snapshots: [], context: overviewContext(manifest))
        let developerGrowth = (overview.usage(.developerTools)?.bytes ?? 0) - (before.usage(.developerTools)?.bytes ?? 0)
        let systemGrowth = (overview.usage(.systemAndMacOS)?.bytes ?? 0) - (before.usage(.systemAndMacOS)?.bytes ?? 0)
        #expect(developerGrowth == 1024 * 1024)
        #expect(systemGrowth == 0)
    }
}

@Test func prunedTree() async throws {
    try await withFixture { manifest in
        let full = try await overviewScan(manifest).root
        let pruned = full.pruned(maxDepth: 2, minBytes: 1_000_000)
        #expect(pruned.allocatedSize == full.allocatedSize)
        #expect(pruned.sharedElsewhereBytes == full.sharedElsewhereBytes)
        let nodes = allNodes(pruned)
        #expect(nodes.map { depth(of: $0, below: pruned) }.max() == 2)
        #expect(nodes.dropFirst().allSatisfy { $0.allocatedSize >= 1_000_000 })
        // Kept nodes keep their own values.
        for node in nodes {
            let original = try #require(full.node(at: node.path))
            #expect(node.allocatedSize == original.allocatedSize)
            #expect(node.fileCount == original.fileCount)
            #expect(node.markers == original.markers)
            #expect(node.newestModification == original.newestModification)
        }
    }
}

// MARK: - Scan cache

/// A whole-disk-shaped result built from the fixture.
private func fixtureWholeDiskScan(_ manifest: FixtureManifest) async throws -> WholeDiskScan {
    let scan = try await overviewScan(manifest)
    let overview = OverviewBuilder.build(scan: scan, capacity: testCapacity(used: scan.root.allocatedSize + 1_000_000_000),
                                         snapshots: [], context: overviewContext(manifest))
    return WholeDiskScan(overview: overview, tree: scan.root)
}

/// A fresh, empty cache folder that is always removed.
private func withCacheFolder(_ body: (ScanCache, URL) async throws -> Void) async throws {
    let folder = freshFolder("ununu-cache")
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(ScanCache(directory: folder), folder)
}

@Test func cacheRoundTrip() async throws {
    try await withFixture { manifest in
        let cached = CachedScan(try await fixtureWholeDiskScan(manifest))
        #expect(cached.schemaVersion == CachedScan.currentSchemaVersion)
        try await withCacheFolder { cache, _ in
            try cache.save(cached)
            #expect(cache.load() == cached)
        }
    }
}

@Test func cacheMissingFile() async throws {
    try await withCacheFolder { cache, _ in
        #expect(cache.load() == nil)
        try cache.clear()
    }
}

@Test func cacheCorruptFileIsIgnoredAndKept() async throws {
    try await withCacheFolder { cache, folder in
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var generator = SystemRandomNumberGenerator()
        let junk = Data((0..<4096).map { _ in UInt8.random(in: 0...255, using: &generator) })
        try junk.write(to: cache.fileURL)
        #expect(cache.load() == nil)
        #expect(try Data(contentsOf: cache.fileURL) == junk)
    }
}

@Test func cacheSchemaMismatch() async throws {
    try await withFixture { manifest in
        let whole = try await fixtureWholeDiskScan(manifest)
        try await withCacheFolder { cache, folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The previous version and a future one.
            for version in [CachedScan.currentSchemaVersion - 1, 999] {
                let other = CachedScan(schemaVersion: version, overview: whole.overview, tree: whole.tree)
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                try encoder.encode(other).write(to: cache.fileURL)
                #expect(cache.load() == nil, "schema \(version)")
                #expect(FileManager.default.fileExists(atPath: cache.fileURL.path))
            }
        }
    }
}

@Test func cacheFilePermissionsAndAtomicSave() async throws {
    try await withFixture { manifest in
        let cached = CachedScan(try await fixtureWholeDiskScan(manifest))
        try await withCacheFolder { cache, folder in
            try cache.save(cached)
            var st = stat()
            #expect(lstat(cache.fileURL.path, &st) == 0)
            #expect(st.st_mode & 0o777 == 0o600)

            try cache.save(cached)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [ScanCache.fileName])
            #expect(lstat(cache.fileURL.path, &st) == 0 && st.st_mode & 0o777 == 0o600)

            try cache.clear()
            #expect(cache.load() == nil)
        }
    }
}

// MARK: - scanWithCache

private func collect(_ stream: AsyncStream<ScanUpdate>) async -> [ScanUpdate] {
    var updates: [ScanUpdate] = []
    for await update in stream { updates.append(update) }
    return updates
}

private func label(_ update: ScanUpdate) -> String {
    switch update {
    case .cached: "cached"
    case .progress: "progress"
    case .finished: "finished"
    case .failed: "failed"
    }
}

@Test func scanWithCacheOrder() async throws {
    try await withFixture { manifest in
        let whole = try await fixtureWholeDiskScan(manifest)
        try await withCacheFolder { cache, _ in
            let scan: @Sendable (@escaping @Sendable (ScanProgress) -> Void) async throws -> WholeDiskScan = { progress in
                progress(ScanProgress(filesScanned: 1, bytesScanned: 4096, currentPath: "/"))
                return whole
            }

            // Empty cache folder: no .cached, ends with .finished, and the result is saved.
            let first = await collect(DiskScanner.scanWithCache(cache: cache, scan: scan)).map(label)
            #expect(first == ["progress", "finished"])
            #expect(cache.load() == CachedScan(whole))

            // Now the folder holds a scan: .cached first, .finished last.
            let second = await collect(DiskScanner.scanWithCache(cache: cache, scan: scan)).map(label)
            #expect(second == ["cached", "progress", "finished"])
        }
    }
}

@Test func scanWithCacheReportsFailures() async throws {
    try await withCacheFolder { cache, _ in
        let failing: @Sendable (@escaping @Sendable (ScanProgress) -> Void) async throws -> WholeDiskScan = { _ in
            throw ScanError.rootNotFound("/nowhere")
        }
        let updates = await collect(DiskScanner.scanWithCache(cache: cache, scan: failing))
        #expect(updates.map(label) == ["failed"])
    }
}

@Test func scanWithCacheSaveFailureStillFinishes() async throws {
    try await withFixture { manifest in
        let whole = try await fixtureWholeDiskScan(manifest)
        // A cache "folder" that is a file: saving must fail.
        let blocker = freshFolder("ununu-cache-blocker")
        defer { try? FileManager.default.removeItem(at: blocker) }
        try Data().write(to: blocker)
        let updates = await collect(DiskScanner.scanWithCache(cache: ScanCache(directory: blocker)) { _ in whole })
        #expect(updates.map(label) == ["failed", "finished"])
    }
}

@Test func stoppingIterationCancelsTheScan() async throws {
    final class Flag: @unchecked Sendable {
        let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set() { lock.lock(); value = true; lock.unlock() }
    }
    let sawCancellation = Flag()
    try await withCacheFolder { cache, _ in
        let endless: @Sendable (@escaping @Sendable (ScanProgress) -> Void) async throws -> WholeDiskScan = { progress in
            progress(ScanProgress(filesScanned: 0, bytesScanned: 0, currentPath: "/"))
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            sawCancellation.set()
            throw CancellationError()
        }
        for await update in DiskScanner.scanWithCache(cache: cache, scan: endless) {
            if case .progress = update { break }
        }
        let deadline = Date().addingTimeInterval(5)
        while !sawCancellation.isSet && Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(sawCancellation.isSet)
    }
}

// MARK: - Full Disk Access

private func probes(_ outcomes: [ProbeOutcome]) -> [ProbeResult] {
    outcomes.enumerated().map { ProbeResult(path: "/probe/\($0.offset)", outcome: $0.element) }
}

@Test func fdaReadableAmongDeniedIsGranted() {
    #expect(FullDiskAccess.evaluate(probes([.deniedByPrivacy, .readable, .deniedByPrivacy, .missing])) == .granted)
}

@Test func fdaPrivacyDenialIsDenied() {
    #expect(FullDiskAccess.evaluate(probes([.deniedByPrivacy, .deniedByPrivacy])) == .denied)
    #expect(FullDiskAccess.evaluate(probes([.missing, .deniedByPrivacy, .missing])) == .denied)
}

@Test func fdaWithoutPrivacySignalIsUnknown() {
    #expect(FullDiskAccess.evaluate(probes([.missing, .deniedByPermissions, .missing])) == .unknown)
    #expect(FullDiskAccess.evaluate([]) == .unknown)
    #expect(FullDiskAccess.evaluate(probes([.otherError])) == .unknown)
}

@Test func fdaProbeOnFakeHome() throws {
    let fm = FileManager.default
    let home = freshFolder("ununu-fda-home")
    let mail = home.appendingPathComponent("Library/Mail")
    try fm.createDirectory(at: home.appendingPathComponent("Library/Safari"), withIntermediateDirectories: true)
    try fm.createDirectory(at: mail, withIntermediateDirectories: true)
    #expect(chmod(mail.path, 0) == 0)
    defer {
        chmod(mail.path, 0o755)
        try? fm.removeItem(at: home)
    }

    let results = FullDiskAccess.probe(home: home)
    #expect(results.map(\.path) == FullDiskAccess.probePaths.map { home.appendingPathComponent($0).path })
    #expect(results.map(\.outcome) == [.missing, .readable, .deniedByPermissions, .missing, .missing])
    #expect(FullDiskAccess.evaluate(results) == .granted)
    #expect(FullDiskAccess.status(home: home) == .granted)
}

/// Calls `onRelease` when deinitialised: captured by a closure, it says when that closure was let go.
private final class ReleaseSignal: Sendable {
    let onRelease: @Sendable () -> Void
    init(_ onRelease: @escaping @Sendable () -> Void) { self.onRelease = onRelease }
    deinit { onRelease() }
}

@Test func fdaUpdatesYieldOnlyChangesAndStopPolling() async throws {
    final class Sequence: @unchecked Sendable {
        let lock = NSLock()
        private var calls = 0
        /// denied, denied, granted, granted, then unknown as an end marker.
        func next() -> FullDiskAccessStatus {
            lock.lock(); defer { lock.unlock() }
            calls += 1
            switch calls {
            case 1, 2: return .denied
            case 3, 4: return .granted
            default: return .unknown
            }
        }
        var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
    }
    let sequence = Sequence()
    let released = OSAllocatedUnfairLock(initialState: false)

    var received: [FullDiskAccessStatus] = []
    do {
        // Only the polling task holds the check closure, and with it the signal: when the signal is released, the
        // task has ended and can never call the check again.
        let signal = ReleaseSignal { released.withLock { $0 = true } }
        let stream = FullDiskAccess.updates(interval: .milliseconds(10), check: { [signal] in
            _ = signal
            return sequence.next()
        })
        for await status in stream {
            if status == .unknown { break }
            received.append(status)
        }
    }
    #expect(received == [.denied, .granted])

    // Ending the iteration cancels the polling task. Wait for it to let go of the check; the deadline is only
    // there so a broken run cannot hang.
    let deadline = Date().addingTimeInterval(10)
    while !released.withLock({ $0 }) && Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
    #expect(released.withLock { $0 }, "the polling task ended")
    // Released means no further call can come: the five calls that produced the statuses, plus any that ran
    // before the cancellation reached the task, are all there will ever be.
    #expect(sequence.count >= 5)
}

@Test func overviewPartialFollowsFullDiskAccess() {
    let root = ScanNode(path: "/data", name: "data", allocatedSize: 1_000, fileCount: 1, directoryCount: 0,
                        newestModification: nil, ownerUID: 501, fullyReadable: true, children: [])
    let scan = ScanResult(root: root, unreadablePaths: [], skippedMountPoints: [], duration: 0)
    let context = OverviewContext(dataRoot: "/data", home: "/data/Users/me")
    let denied = OverviewBuilder.build(scan: scan, capacity: testCapacity(used: 1_000), snapshots: [], context: context,
                                       fullDiskAccess: .denied)
    let granted = OverviewBuilder.build(scan: scan, capacity: testCapacity(used: 1_000), snapshots: [], context: context,
                                        fullDiskAccess: .granted)
    #expect(denied.unreadableCount == 0 && denied.partial)
    #expect(denied.fullDiskAccess == .denied)
    #expect(granted.unreadableCount == 0 && !granted.partial)
    #expect(granted.fullDiskAccess == .granted)
}

// MARK: - Collapsed names and links from outside the scan

@Test func collapsedNamesKeepSizeButDropChildren() async throws {
    try await withFixture { manifest in
        let project = manifest.home + "/Desktop/projects/old-web"
        let plain = try await scan(project, ScanOptions(retainDepth: 12)).root
        let collapsed = try await scan(project, ScanOptions(retainDepth: 12, collapsedNames: ["node_modules"])).root
        let plainModules = try #require(plain.children.first { $0.name == "node_modules" })
        let collapsedModules = try #require(collapsed.children.first { $0.name == "node_modules" })
        #expect(!plainModules.children.isEmpty)
        #expect(collapsedModules.children.isEmpty)
        #expect(collapsedModules.allocatedSize == plainModules.allocatedSize)
        #expect(collapsedModules.fileCount == plainModules.fileCount)
        #expect(collapsed.allocatedSize == plain.allocatedSize)
        // Other folders keep their children.
        #expect(collapsed.children.first { $0.name == ".next" }?.children.isEmpty == false)
    }
}

@Test func externalLinksCountAsSharedWhenAsked() async throws {
    try await withFixture { manifest in
        let modules = manifest.home + "/Desktop/projects/pnpm-app/node_modules"
        let on = try await scan(modules, ScanOptions(countExternalLinksAsShared: true)).root
        #expect(on.allocatedSize == 0)
        #expect(on.sharedElsewhereBytes == 3_932_160)
        let off = try await scan(modules).root
        #expect(off.allocatedSize == 3_932_160)
        #expect(off.sharedElsewhereBytes == 0)

        // On the whole home every link is inside the scan, so both settings agree.
        let homeOn = try await scan(manifest.home, ScanOptions(countExternalLinksAsShared: true))
        let homeOff = try await scan(manifest.home)
        #expect(homeOn.root.allocatedSize == homeOff.root.allocatedSize)
        #expect(homeOn.root.sharedElsewhereBytes == homeOff.root.sharedElsewhereBytes)
        #expect(homeOn.hardLinkSavings == homeOff.hardLinkSavings)
    }
}
