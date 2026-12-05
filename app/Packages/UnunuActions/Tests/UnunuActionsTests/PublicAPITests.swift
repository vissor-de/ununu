// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuRules
import UnunuSafety
@testable import UnunuActions

// Small public helpers: texts, rounding, cancellation state, standard locations and tool resolution.

@Test func terminalTrashCommandQuotesThePath() {
    #expect(CleanPlanner.terminalTrashCommand("/Library/Caches/x") == #"sudo mv '/Library/Caches/x' "$HOME/.Trash/""#)
    #expect(CleanPlanner.terminalTrashCommand("/Library/Bob's Tool") == #"sudo mv '/Library/Bob'\''s Tool' "$HOME/.Trash/""#)
    // Shell characters stay inside the single quotes.
    #expect(CleanPlanner.terminalTrashCommand("/Library/$(rm -rf ~); x") == #"sudo mv '/Library/$(rm -rf ~); x' "$HOME/.Trash/""#)
}

@Test func storableDatesRoundToWholeMilliseconds() {
    let date = Date(timeIntervalSince1970: 1_800_000_000.123456)
    #expect(HistoryEntry.storable(date).timeIntervalSince1970 == 1_800_000_000.123)
    #expect(HistoryEntry.storable(Date(timeIntervalSince1970: 1_800_000_000.9996)).timeIntervalSince1970 == 1_800_000_001)
    #expect(HistoryEntry.storable(HistoryEntry.storable(date)) == HistoryEntry.storable(date))
}

@Test func gigabytesUseOneDecimalAndDecimalUnits() {
    #expect(HistoryEntry.gigabytes(0) == "0.0 GB")
    #expect(HistoryEntry.gigabytes(1_000_000_000) == "1.0 GB")
    #expect(HistoryEntry.gigabytes(2_560_000_000) == "2.6 GB")
    #expect(HistoryEntry.gigabytes(49_000_000) == "0.0 GB")
    #expect(HistoryEntry.gigabytes(1_073_741_824) == "1.1 GB")
}

@Test func cancellationStates() {
    let stop = CleanCancellation()
    #expect(!stop.isCancelled && !stop.stopsBeforeNextStep)
    stop.stopAfterCurrentStep()
    #expect(!stop.isCancelled, "Stop is not a hard cancel")
    #expect(stop.stopsBeforeNextStep)

    let cancel = CleanCancellation()
    cancel.cancel()
    cancel.cancel()
    #expect(cancel.isCancelled && cancel.stopsBeforeNextStep)
}

@Test func standardLocationsAreInTheRealHome() {
    let history = HistoryStore.standard.fileURL
    #expect(history.lastPathComponent == HistoryStore.fileName)
    #expect(history.deletingLastPathComponent().lastPathComponent == "Ununu")
    #expect(history.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "Application Support")
    #expect(CleanSession.userTrashFolder == ToolResolver.realHome + "/.Trash")
    #expect(ToolResolver.realHome.hasPrefix("/"))
}

@Test func resolverFindsACommandOnlyWhereItMayBeInstalled() throws {
    let base = realPath(FileManager.default.temporaryDirectory.path) + "/ununu-resolve-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: base) }
    let homebrew = base + "/opt/homebrew/bin", stray = base + "/tools", usrBin = base + "/usr/bin"
    for (folder, tool) in [(homebrew, "npm"), (homebrew, "xcrun"), (stray, "pnpm"), (usrBin, "pip3")] {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: URL(fileURLWithPath: folder + "/" + tool))
        chmod(folder + "/" + tool, 0o755)
    }
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: URL(fileURLWithPath: homebrew + "/yarn"))
    chmod(homebrew + "/yarn", 0o644)  // not executable

    let resolver = ToolResolver(searchDirectories: [stray, usrBin, homebrew], home: base + "/home", systemRoot: base)
    func entry(_ tool: String) throws -> AllowedCommand { try #require(AllowedCommands.commands.first { $0.tool == tool }) }
    #expect(resolver.resolve(try entry("npm")) == homebrew + "/npm")
    #expect(resolver.resolve(try entry("xcrun")) == nil, "xcrun only from /usr/bin")
    #expect(resolver.resolve(try entry("pnpm")) == nil, "a folder no entry names")
    #expect(resolver.resolve(try entry("pip3")) == nil, "pip3 never from /usr/bin")
    #expect(resolver.resolve(try entry("yarn")) == nil)
    // By name alone the stray tool is found; only the command form checks the folder.
    #expect(resolver.resolve("pnpm") == stray + "/pnpm")
}

@Test func refusalAndFileErrorTexts() {
    #expect(LargeFileTrash.Refusal.denied(.missing).description == "This file no longer exists")
    #expect(LargeFileTrash.Refusal.denied(.symlink).description == DenyReason.symlink.plainText + ", so it was left alone")
    #expect(LargeFileTrash.Refusal.moveFailed("disk full").description == "disk full")
    let refusals: [LargeFileTrash.Refusal] = [.notFoundThisSession, .notARegularFile, .outsideHome, .capacityUnreadable,
                                              .denied(.gitTracked)]
    #expect(Set(refusals.map(\.description)).count == refusals.count)
    #expect(refusals.allSatisfy { !$0.description.isEmpty })

    #expect(FileOperationError.notAFileOrFolder("/a").description.hasSuffix("/a"))
    #expect(FileOperationError.symlink("/a").description.hasSuffix("/a"))
    #expect(FileOperationError.renameFailed(path: "/a", errno: ENOENT).description.contains("No such file or directory"))
    #expect(FileOperationError.removeFailed(renamedPath: "/r", errno: EACCES).description.hasSuffix("/r"))
    #expect(FileOperationError.trashFailed(path: "/a", message: "busy").description.hasSuffix(": busy"))
}

@Test func twoStoresOnTheSameFolderLoseNothing() throws {
    let folder = URL(fileURLWithPath: realPath(FileManager.default.temporaryDirectory.path) + "/ununu-history-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    // Two separate store values, as the app and the command-line tool would have, writing at the same time.
    let stores = [HistoryStore(directory: folder), HistoryStore(directory: folder)]
    DispatchQueue.concurrentPerform(iterations: 2) { writer in
        for index in 0..<15 {
            let id = writer * 100 + index
            do { try stores[writer].append(storedEntry(id: id, at: 1_800_000_000 + Double(id))) } catch { Issue.record("\(error)") }
        }
    }
    let ids = Set(stores[0].load().map(\.id))
    #expect(ids.count == 30)
    #expect(ids == Set((0..<15).flatMap { [storedEntry(id: $0).id, storedEntry(id: 100 + $0).id] }))
}
