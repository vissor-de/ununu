// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuFixtures
@testable import UnunuScan

// LargeFileFinder on UnunuFixtures. The threshold is lowered to megabytes so the fixture stays small.

private let MB = 1024 * 1024

private func withLargeFixture(_ body: (_ home: String) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-large-test-\(UUID().uuidString)")
    defer { try? FixtureHome.remove(at: root) }
    let manifest = try FixtureHome.build(at: root)
    try await body(manifest.home)
}

/// Writes `size` bytes of incompressible data, creating folders on the way.
private func write(_ path: String, size: Int) throws {
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                            withIntermediateDirectories: true)
    var data = Data(count: size)
    data.withUnsafeMutableBytes { raw in
        let words = raw.bindMemory(to: UInt64.self)
        var x: UInt64 = 0x9E37_79B9_7F4A_7C15 ^ UInt64(path.utf8.count)
        for i in 0..<words.count { x = x &* 6364136223846793005 &+ 1442695040888963407; words[i] = x }
    }
    try data.write(to: URL(fileURLWithPath: path))
}

private func finder(_ home: String, minimum: Int = 2 * MB, excluded: Set<String> = [],
                    isPackage: @escaping @Sendable (String) -> Bool = LargeFileFinder.launchServicesIsPackage) -> LargeFileFinder {
    LargeFileFinder(home: home, excludedPaths: excluded, minimumBytes: Int64(minimum), maxConcurrency: 4,
                    dates: { _ in LargeFileFinder.FileDates() }, isPackage: isPackage)
}

private func relative(_ search: LargeFileSearch, _ home: String) -> Set<String> {
    let normalized = LargeFileFinder.realPath(DirectoryWalker.normalize(URL(fileURLWithPath: home)))
    return Set(search.files.map { String($0.path.dropFirst(normalized.count + 1)) })
}

@Test func largeFilesThreshold() async throws {
    try await withLargeFixture { home in
        try write(home + "/Media/just-under.bin", size: 2 * MB - 4096)
        try write(home + "/Media/exactly.bin", size: 2 * MB)
        try write(home + "/Media/big.bin", size: 6 * MB)
        let search = try await finder(home).find()
        let found = relative(search, home)
        #expect(found.contains("Media/exactly.bin"))
        #expect(found.contains("Media/big.bin"))
        #expect(found.contains("Downloads/Old-Installer.dmg"), "2 MB in the fixture")
        #expect(found.contains("Downloads/screen-recording.mov"))
        #expect(!found.contains("Media/just-under.bin"))
        #expect(!found.contains("Downloads/Setup.pkg"), "1 MB in the fixture")
        #expect(search.files.allSatisfy { $0.allocatedSize >= 2 * Int64(MB) })
        #expect(search.files.first?.name == "big.bin", "largest first")
        let sizes = search.files.map(\.allocatedSize)
        #expect(sizes == sizes.sorted(by: >))
        #expect(search.filesLookedAt > 20)
    }
}

@Test func largeFilesSkipRules() async throws {
    try await withLargeFixture { home in
        try write(home + "/Library/Big/in-library.bin", size: 3 * MB)
        try write(home + "/.Trash/in-trash.bin", size: 3 * MB)
        try write(home + "/Apps/Tool.app/Contents/Resources/in-app.bin", size: 3 * MB)
        try write(home + "/Work/Project.custompkg/inside-package.bin", size: 3 * MB)
        try write(home + "/Work/Matched/node_modules/in-match.bin", size: 3 * MB)
        try write(home + "/Work/kept.bin", size: 3 * MB)
        let search = try await finder(home, excluded: [home + "/Work/Matched/node_modules"],
                                      isPackage: { $0.hasSuffix(".custompkg") }).find()
        let found = relative(search, home)
        #expect(found.contains("Work/kept.bin"))
        #expect(!found.contains { $0.hasPrefix("Library/") }, "~/Library is skipped")
        #expect(!found.contains(".Trash/in-trash.bin"), "~/.Trash is skipped")
        #expect(!found.contains("Apps/Tool.app/Contents/Resources/in-app.bin"), ".app insides are skipped")
        #expect(!found.contains("Work/Project.custompkg/inside-package.bin"), "package insides are skipped")
        #expect(!found.contains("Work/Matched/node_modules/in-match.bin"), "rule matches are skipped")
    }
}

@Test func largeFilesDoNotFollowSymlinks() async throws {
    let outside = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-large-outside-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: outside) }
    try write(outside.path + "/elsewhere.bin", size: 3 * MB)
    try await withLargeFixture { home in
        try FileManager.default.createSymbolicLink(atPath: home + "/LinkedFolder", withDestinationPath: outside.path)
        try FileManager.default.createSymbolicLink(atPath: home + "/linked-file.bin",
                                                   withDestinationPath: outside.path + "/elsewhere.bin")
        let found = relative(try await finder(home).find(), home)
        #expect(!found.contains { $0.contains("elsewhere") || $0.contains("Linked") || $0 == "linked-file.bin" })
    }
}

@Test func largeFilesHardLinksListedOnce() async throws {
    try await withLargeFixture { home in
        try write(home + "/A/original.bin", size: 3 * MB)
        try FileManager.default.createDirectory(atPath: home + "/B", withIntermediateDirectories: true)
        #expect(link(home + "/A/original.bin", home + "/B/second-name.bin") == 0)
        let found = relative(try await finder(home).find(), home)
        #expect(found.intersection(["A/original.bin", "B/second-name.bin"]).count == 1)
    }
}

@Test func largeFilesVirtualMachineBundleIsOneItem() async throws {
    try await withLargeFixture { home in
        try write(home + "/VMs/Windows.pvm/disk.hdd/part-1.bin", size: 2 * MB)
        try write(home + "/VMs/Windows.pvm/disk.hdd/part-2.bin", size: 2 * MB)
        let search = try await finder(home, minimum: 3 * MB).find()
        let vm = search.files.first { $0.name == "Windows.pvm" }
        #expect(vm?.isFolder == true)
        #expect(vm?.allocatedSize == 4 * Int64(MB))
        #expect(!relative(search, home).contains { $0.contains("part-") })
    }
}

@Test func largeFilesCancellation() async throws {
    try await withLargeFixture { home in
        let task = Task { try await finder(home).find() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

@Test func largeFilesCancellationMidWalk() async throws {
    try await withLargeFixture { home in
        // One worker, held inside its first progress report (sent right after the home folder is read, while its
        // subfolders are still queued) until the task is cancelled. So the cancel always lands mid-walk.
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let reported = OSAllocatedUnfairLockBox()
        let f = LargeFileFinder(home: home, minimumBytes: Int64(2 * MB), maxConcurrency: 1,
                                dates: { _ in LargeFileFinder.FileDates() }, isPackage: { _ in false })
        let task = Task {
            try await f.find { _ in
                reported.bump()
                if reported.value == 1 { _ = gate.wait(timeout: .now() + 60) }
            }
        }
        // The deadline is only there so a broken run cannot hang.
        let deadline = Date().addingTimeInterval(30)
        while reported.value == 0 && Date() < deadline { try await Task.sleep(nanoseconds: 2_000_000) }
        try #require(reported.value == 1)
        task.cancel()
        gate.signal()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

@Test func largeFilesRootErrors() async throws {
    await #expect(throws: ScanError.self) {
        try await LargeFileFinder(home: "/nonexistent-ununu-home").find()
    }
}

@Test func bulkReaderFlagsAreReadWhenAsked() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-flags-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try write(folder.path + "/plain.bin", size: 8192)
    #expect(chflags(folder.path + "/plain.bin", UInt32(UF_NODUMP)) == 0)
    let fd = open(folder.path, O_RDONLY | O_DIRECTORY)
    defer { close(fd) }
    var entries: [RawEntry] = []
    #expect(BulkReader(flags: true).readAll(fd: fd, into: &entries) == 0)
    let entry = try #require(entries.first { $0.name == "plain.bin" })
    #expect(entry.flags & UInt32(UF_NODUMP) != 0)
    #expect(entry.flags & LargeFileFinder.datalessFlag == 0)
    #expect(entry.allocatedSize == 8192)
    #expect(entry.kind == .file)
}

private final class OSAllocatedUnfairLockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func bump() { lock.withLock { count += 1 } }
}

@Test func largeFilesSkipCloudOnlyPlaceholders() {
    // SF_DATALESS cannot be set from a test, so the decision is checked on hand-made entries.
    let walk = LargeFileWalk(root: "/h", device: 7, skipped: ["/h/Library"], minimumBytes: 100, isPackage: { _ in false },
                             workerCount: 1, progress: nil)
    func entry(_ name: String, _ kind: RawEntry.Kind, size: Int64 = 0, flags: UInt32 = 0) -> RawEntry {
        RawEntry(name: name, kind: kind, deviceID: 7, allocatedSize: size, flags: flags)
    }
    let dataless = LargeFileFinder.datalessFlag
    #expect(walk.decide(entry("big.mov", .file, size: 500), path: "/h/big.mov") == .file)
    #expect(walk.decide(entry("cloud.mov", .file, size: 500, flags: dataless), path: "/h/cloud.mov") == .looked)
    #expect(walk.decide(entry("small.mov", .file, size: 99), path: "/h/small.mov") == .looked)
    #expect(walk.decide(entry("Docs", .directory), path: "/h/Docs") == .folder)
    #expect(walk.decide(entry("CloudDocs", .directory, flags: dataless), path: "/h/CloudDocs") == .skip)
    #expect(walk.decide(entry("Library", .directory), path: "/h/Library") == .skip)
    #expect(walk.decide(entry("Win.pvm", .directory), path: "/h/Win.pvm") == .itemFolder)
    #expect(walk.decide(entry("Mac.utm", .directory), path: "/h/Mac.utm") == .itemFolder)
    #expect(walk.decide(entry("Tool.app", .directory), path: "/h/Tool.app") == .skip)
    var otherVolume = entry("Mounted", .directory)
    otherVolume.deviceID = 9
    #expect(walk.decide(otherVolume, path: "/h/Mounted") == .skip)
    #expect(walk.decide(entry("link", .symlink), path: "/h/link") == .looked)
}

@Test func largeFilesReturnsRealPaths() async throws {
    try await withLargeFixture { home in
        try write(home + "/Media/big.bin", size: 3 * MB)
        let search = try await finder(home).find()
        for file in search.files { #expect(LargeFileFinder.realPath(file.path) == file.path) }
        #expect(!search.files.isEmpty)
    }
}

// MARK: Dates

private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

@Test func lastUsePrefersTheOpenDate() {
    let use = LastUse.pick(opened: t0, added: t0 + 500, created: t0 + 600, modified: t0 + 700)
    #expect(use == LastUse(.opened, t0))
}

@Test func lastUseFallsBackToTheNewestDate() {
    #expect(LastUse.pick(opened: nil, added: t0 + 300, created: t0 + 100, modified: t0 + 200) == LastUse(.added, t0 + 300))
    #expect(LastUse.pick(opened: nil, added: t0 + 100, created: t0 + 300, modified: t0 + 200) == LastUse(.created, t0 + 300))
    #expect(LastUse.pick(opened: nil, added: t0 + 100, created: t0 + 200, modified: t0 + 300) == LastUse(.changed, t0 + 300))
    #expect(LastUse.pick(opened: nil, added: nil, created: nil, modified: t0) == LastUse(.changed, t0))
    #expect(LastUse.pick(opened: nil, added: t0, created: t0, modified: t0) == LastUse(.added, t0), "a tie keeps the earlier source")
    #expect(LastUse.pick(opened: nil, added: nil, created: nil, modified: nil) == nil)
}

@Test func fileDatesReadsTheFileSystem() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-dates-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.path + "/old.bin"
    try write(path, size: 4096)
    let created = Date(timeIntervalSince1970: 1_500_000_000), modified = Date(timeIntervalSince1970: 1_600_000_000)
    try FileManager.default.setAttributes([.creationDate: created, .modificationDate: modified], ofItemAtPath: path)
    let dates = LargeFileFinder.fileDates(path)
    #expect(dates.created == created)
    #expect(dates.modified == modified)
    #expect(dates.added != nil, "the folder's added date")
}

@Test func largeFilesGetALastUse() async throws {
    try await withLargeFixture { home in
        try write(home + "/Media/big.bin", size: 3 * MB)
        let changed = Date(timeIntervalSince1970: 1_600_000_000)
        let f = LargeFileFinder(home: home, minimumBytes: Int64(2 * MB), maxConcurrency: 2,
                                dates: { _ in LargeFileFinder.FileDates(added: changed - 10, modified: changed) })
        let found = try await f.find().files.first { $0.name == "big.bin" }
        #expect(found?.lastUse == LastUse(.changed, changed))
    }
}

@Test func largeFilesSkipNeverTouchFoldersButNotSiblings() async throws {
    try await withLargeFixture { home in
        try write(home + "/Desktop/sample-app/inside.bin", size: 3 * MB)
        try write(home + "/Desktop/sample-app/deep/deeper.bin", size: 3 * MB)
        try write(home + "/Desktop/sample-app2/sibling.bin", size: 3 * MB)
        try write(home + "/Desktop/exact.bin", size: 3 * MB)
        let found = relative(try await finder(home, excluded: [home + "/Desktop/sample-app", home + "/Desktop/exact.bin"]).find(), home)
        #expect(!found.contains("Desktop/sample-app/inside.bin"))
        #expect(!found.contains("Desktop/sample-app/deep/deeper.bin"))
        #expect(!found.contains("Desktop/exact.bin"), "an excluded path that is a file")
        #expect(found.contains("Desktop/sample-app2/sibling.bin"), "a sibling with the same prefix is not excluded")
    }
}
