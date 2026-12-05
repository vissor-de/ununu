// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuFixtures
import UnunuRules
@testable import UnunuActions

// "Empty these from the Trash afterwards": only inside a fixture, with FixtureTrash. The user's real Trash is never
// touched here.

extension ExecFixture {
    func emptyingSession(_ fileOps: (any FileOperations)? = nil,
                         readings: [Int64?] = [100_000_000_000, 100_000_000_000]) -> CleanSession {
        let capacities = CapacityReadings(readings)
        return CleanSession(executor: executor(fileOps), history: store, volume: URL(fileURLWithPath: rootPath),
                            readCapacity: { try capacities.next($0) }, snapshotCount: { 0 }, trashFolder: trash)
    }
}

/// FixtureTrash, except that deleting the named item from the Trash fails before anything is touched.
struct FailingTrashDelete: FileOperations {
    let base: FixtureTrash
    let failingName: String
    struct Refused: Error, CustomStringConvertible { var description: String { "Operation not permitted" } }

    func moveToTrash(_ path: String) throws -> String { try base.moveToTrash(path) }
    func deleteRecursively(_ path: String) throws {
        if path.hasPrefix(base.trashFolder + "/") && (path as NSString).lastPathComponent == failingName { throw Refused() }
        try base.deleteRecursively(path)
    }
}

@Test func emptiesOnlyTheRunsOwnTrashedItems() async throws {
    try await withExecFixture { fx in
        // Something the user put in the Trash earlier.
        try FileManager.default.createDirectory(atPath: fx.trash, withIntermediateDirectories: true)
        let earlier = fx.trash + "/Earlier.txt"
        try Data("keep me".utf8).write(to: URL(fileURLWithPath: earlier))
        let earlierFolder = fx.trash + "/Earlier folder"
        try FileManager.default.createDirectory(atPath: earlierFolder, withIntermediateDirectories: true)
        try Data("me too".utf8).write(to: URL(fileURLWithPath: earlierFolder + "/inside.txt"))
        let before = try contentHashes(fx.trash)

        let plan = try await fx.plan()
        let entry = try entry(of: await runSession(fx.emptyingSession(), plan, emptyTrashedItems: true))
        let trashed = entry.items.filter { if case .trashed = $0.outcome { true } else { false } }
        #expect(trashed.count >= 2)
        for item in trashed {
            #expect(item.emptiedFromTrash)
            #expect(item.emptyError == nil)
            #expect(!item.canPutBack)
            #expect(!exists(try #require(item.trashPath)))
            #expect(throws: PutBackError.emptiedFromTrash) { try fx.store.putBack(itemId: item.id, in: entry.id) }
        }
        // Only what was there before is left, unchanged.
        #expect(try contentHashes(fx.trash) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fx.trash).sorted() == ["Earlier folder", "Earlier.txt"])
        #expect(!entry.explanations.contains { $0.reason == .inTrash })
        #expect(fx.store.load().first?.items.filter(\.emptiedFromTrash).count == trashed.count)
    }
}

@Test func leavesTheTrashAloneWhenNotAsked() async throws {
    try await withExecFixture { fx in
        let entry = try entry(of: await runSession(fx.emptyingSession(), try await fx.plan()))
        let trashed = entry.items.filter { if case .trashed = $0.outcome { true } else { false } }
        #expect(!trashed.isEmpty)
        #expect(trashed.allSatisfy { !$0.emptiedFromTrash && $0.canPutBack && exists($0.trashPath!) })
        #expect(entry.explanations.contains { $0.reason == .inTrash })
    }
}

@Test func refusesTrashPathsOutsideTheTrash() async throws {
    try await withExecFixture { fx in
        try FileManager.default.createDirectory(atPath: fx.trash, withIntermediateDirectories: true)
        let outside = fx.rootPath + "/outside"
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        try Data("precious".utf8).write(to: URL(fileURLWithPath: outside + "/file.txt"))
        let deeper = fx.trash + "/Folder"
        try FileManager.default.createDirectory(atPath: deeper, withIntermediateDirectories: true)
        try Data("nested".utf8).write(to: URL(fileURLWithPath: deeper + "/nested.txt"))
        // A symlink inside the Trash pointing out of it.
        let link = fx.trash + "/link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: outside)
        let candidates = [outside, outside + "/file.txt", fx.trash + "/../outside", fx.trash + "/./link", deeper + "/nested.txt",
                          fx.trash, "relative/path", link]
        let report = syntheticReport(candidates.map { (.trash, .trashed(trashPath: $0), 1) })
        let results = fx.emptyingSession().emptyFromTrash(report)

        for path in candidates.dropLast() {
            #expect(results[path] == .failed(CleanSession.notInTrashText, leftAt: nil), "\(path)")
        }
        // The symlink is directly inside the Trash, but deleting refuses symlinks and never follows them.
        guard case .failed(let message, _)? = results[link] else { Issue.record("symlink was not refused"); return }
        #expect(message.contains("symbolic link"))
        #expect(exists(outside + "/file.txt") && exists(deeper + "/nested.txt") && exists(link))
    }
}

@Test func aPartialFailureKeepsThatItemTrashed() async throws {
    try await withExecFixture { fx in
        let fileOps = FailingTrashDelete(base: FixtureTrash(trashFolder: fx.trash), failingName: "Old-Installer.dmg")
        let entry = try entry(of: await runSession(fx.emptyingSession(fileOps), try await fx.plan(), emptyTrashedItems: true))
        let failedPath = fx.path("Downloads/Old-Installer.dmg")
        var found: HistoryItem?
        var others: [HistoryItem] = []
        for item in entry.items {
            if item.path == failedPath { found = item } else if case .trashed = item.outcome { others.append(item) }
        }
        let failed = try #require(found)
        #expect(failed.outcome == .trashed(trashPath: fx.trash + "/Old-Installer.dmg"))
        #expect(!failed.emptiedFromTrash)
        #expect(failed.emptyError == "Operation not permitted")
        #expect(failed.canPutBack && exists(fx.trash + "/Old-Installer.dmg"))

        #expect(!others.isEmpty && others.allSatisfy(\.emptiedFromTrash))
        // Only the item still in the Trash is explained as being there.
        let inTrash = try #require(entry.explanations.first { $0.reason == .inTrash })
        #expect(inTrash.bytes == failed.allocatedSize)
    }
}

@Test func oldHistoryWithoutTheNewFieldsDecodes() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-old-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = HistoryStore(directory: folder)
    try store.append(storedEntry(id: 1))
    var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
    var entries = try #require(json["entries"] as? [[String: Any]])
    var items = try #require(entries[0]["items"] as? [[String: Any]])
    #expect(items[0]["emptiedFromTrash"] as? Bool == false)
    items[0].removeValue(forKey: "emptiedFromTrash")
    items[0].removeValue(forKey: "emptyError")
    entries[0]["items"] = items
    json["entries"] = entries
    try JSONSerialization.data(withJSONObject: json).write(to: store.fileURL)

    let loaded = store.load()
    #expect(loaded == [storedEntry(id: 1)])
    #expect(loaded.first?.items.first?.emptiedFromTrash == false)
    #expect(loaded.first?.items.first?.emptyError == nil)
}
