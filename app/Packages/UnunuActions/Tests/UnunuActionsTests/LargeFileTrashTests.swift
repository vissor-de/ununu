// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuFixtures
import UnunuSafety
import UnunuScan
@testable import UnunuActions

// Move to Trash on Large files, inside a fixture with FixtureTrash. The user's real Trash is never touched.

private struct LargeTrashFixture {
    let root: URL
    let home: String
    let trash: String
    let history: HistoryStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-large-trash-\(UUID().uuidString)")
        let manifest = try FixtureHome.build(at: root)
        home = Self.real(manifest.home)
        trash = Self.real(root.path) + "/FixtureTrash"
        history = HistoryStore(directory: URL(fileURLWithPath: root.path + "/history"))
    }

    /// realpath(3): URL.resolvingSymlinksInPath drops /private from /private/var.
    static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func remove() { try? FixtureHome.remove(at: root) }

    func mover(_ readings: [Int64?] = [100_000_000_000, 100_004_000_000]) -> LargeFileTrash {
        let capacities = CapacityReadings(readings)
        return LargeFileTrash(fileOps: FixtureTrash(trashFolder: trash), history: history,
                              safetyGuard: SafetyGuard(home: URL(fileURLWithPath: home)), volume: URL(fileURLWithPath: home),
                              readCapacity: { try capacities.next($0) }, snapshotCount: { 0 })
    }

    func file(_ relative: String, size: Int = 64 * 1024) throws -> LargeFile {
        let path = home + "/" + relative
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: size).write(to: URL(fileURLWithPath: path))
        return LargeFile(path: path, name: (path as NSString).lastPathComponent, allocatedSize: Int64(size), lastUse: nil,
                         contentType: nil)
    }
}

@Test func largeFileMovesToTrashWithOneHistoryItem() async throws {
    let fx = try LargeTrashFixture()
    defer { fx.remove() }
    let file = try fx.file("Movies/Render.mov")
    let result = await fx.mover().moveToTrash(file, knownPaths: [file.path])
    let moved = try result.get()
    #expect(!FileManager.default.fileExists(atPath: file.path))
    #expect(FileManager.default.fileExists(atPath: moved.trashPath))
    #expect(moved.trashPath.hasPrefix(fx.trash + "/"))
    #expect(moved.historyError == nil)

    let entry = try #require(fx.history.load().first)
    #expect(entry == moved.entry)
    #expect(entry.items.count == 1)
    let item = try #require(entry.items.first)
    #expect(item.ruleId == "large-file")
    #expect(item.ruleName == "Large file")
    #expect(item.method == .trash)
    #expect(item.path == file.path)
    #expect(item.trashPath == moved.trashPath)
    #expect(item.allocatedSize == file.allocatedSize)
    #expect(entry.measuredGainBytes == 4_000_000, "read before and after, as CleanSession does")
    #expect(entry.explanations.contains { $0.reason == .inTrash })
}

@Test func largeFileRefusals() async throws {
    let fx = try LargeTrashFixture()
    defer { fx.remove() }
    let mover = fx.mover()
    let file = try fx.file("Documents/big.iso")

    // Not returned by this session's search.
    #expect(mover.refusal(for: file.path, knownPaths: []) == .notFoundThisSession)
    // Gone.
    let gone = fx.home + "/Documents/gone.iso"
    #expect(mover.refusal(for: gone, knownPaths: [gone]) == .denied(.missing))
    // A folder that is not a virtual machine bundle.
    let folder = fx.home + "/Documents/Folder"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    #expect(mover.refusal(for: folder, knownPaths: [folder], isFolderItem: true) == .notARegularFile)
    // A symlink.
    let link = fx.home + "/Documents/link.iso"
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: file.path)
    #expect(mover.refusal(for: link, knownPaths: [link]) == .denied(.symlink))
    // Outside home.
    let outside = try LargeTrashFixture()
    defer { outside.remove() }
    let other = try outside.file("Movies/other.mov")
    #expect(mover.refusal(for: other.path, knownPaths: [other.path]) == .outsideHome)
    // The docs/04 deny list.
    let ssh = try fx.file(".ssh/id_big")
    #expect(mover.refusal(for: ssh.path, knownPaths: [ssh.path]) == .denied(.protectedLocation(".ssh")))
    let git = try fx.file("Code/repo/.git/objects/pack/big.pack")
    #expect(mover.refusal(for: git.path, knownPaths: [git.path]) == .denied(.gitFolder))
    let library = try fx.file("Pictures/Photos Library.photoslibrary/originals/big.heic")
    #expect(mover.refusal(for: library.path, knownPaths: [library.path]) == .denied(.mediaLibrary))
    // A virtual machine bundle listed as one item is allowed.
    let vm = fx.home + "/Parallels/Windows.pvm"
    try FileManager.default.createDirectory(atPath: vm, withIntermediateDirectories: true)
    #expect(mover.refusal(for: vm, knownPaths: [vm], isFolderItem: true) == nil)
    // And the plain case.
    #expect(mover.refusal(for: file.path, knownPaths: [file.path]) == nil)

    // A refused move changes nothing and writes no history.
    let result = await mover.moveToTrash(file, knownPaths: [])
    #expect(result == .failure(.notFoundThisSession))
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(fx.history.load().isEmpty)
}

@Test func largeFileNotMovedWhenFreeSpaceUnreadable() async throws {
    let fx = try LargeTrashFixture()
    defer { fx.remove() }
    let file = try fx.file("Downloads/big.dmg")
    let result = await fx.mover([nil]).moveToTrash(file, knownPaths: [file.path])
    #expect(result == .failure(.capacityUnreadable))
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(fx.history.load().isEmpty)
}

@Test func largeFileMoveFailureIsReported() async throws {
    let fx = try LargeTrashFixture()
    defer { fx.remove() }
    let file = try fx.file("Downloads/locked/big.dmg")
    let folder = (file.path as NSString).deletingLastPathComponent
    chmod(folder, 0o555)
    defer { chmod(folder, 0o755) }
    let result = await fx.mover().moveToTrash(file, knownPaths: [file.path])
    guard case .failure(.moveFailed(let message)) = result else {
        Issue.record("expected moveFailed, got \(result)")
        return
    }
    #expect(!message.isEmpty)
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(fx.history.load().isEmpty)
}

// MARK: - Files in use or tracked by git

@Test func largeFileOpenInAnAppIsLeftAlone() async throws {
    let fx = try LargeTrashFixture()
    defer { fx.remove() }
    let file = try fx.file("Movies/Running.vmdk")
    let capacities = CapacityReadings([100, 200])
    let mover = LargeFileTrash(fileOps: FixtureTrash(trashFolder: fx.trash), history: fx.history,
                               safetyGuard: SafetyGuard(home: URL(fileURLWithPath: fx.home)), volume: URL(fileURLWithPath: fx.home),
                               readCapacity: { try capacities.next($0) }, snapshotCount: { 0 },
                               openBy: { path, _ in path == file.path ? [.appRunning(name: "UTM")] : [] })
    let result = await mover.moveToTrash(file, knownPaths: [file.path])
    #expect(result == .failure(.denied(.inUse([.appRunning(name: "UTM")]))))
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(fx.history.load().isEmpty)
}

@Test(.tags(.system), .unlessSystemSkipped) func largeFileTrackedByGitIsLeftAlone() async throws {
    let fx = try LargeTrashFixture()
    defer { fx.remove() }
    let file = try fx.file("Desktop/projects/assets/hero.mov")
    let repo = fx.home + "/Desktop/projects/assets"
    for arguments in [["init", "-q"], ["add", "hero.mov"], ["-c", "user.name=T", "-c", "user.email=t@example.invalid",
                                                            "-c", "commit.gpgsign=false", "commit", "-q", "-m", "a"]] {
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-C", repo] + arguments
        git.environment = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "HOME": fx.home, "PATH": "/usr/bin:/bin"]
        git.standardOutput = FileHandle.nullDevice
        git.standardError = FileHandle.nullDevice
        try git.run()
        git.waitUntilExit()
    }
    let result = await fx.mover().moveToTrash(file, knownPaths: [file.path])
    #expect(result == .failure(.denied(.gitTracked)))
    #expect(FileManager.default.fileExists(atPath: file.path))
}
