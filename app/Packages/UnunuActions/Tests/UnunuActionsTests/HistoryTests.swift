// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CryptoKit
import Darwin
import Foundation
import os
import Testing
import UnunuFixtures
import UnunuRules
import UnunuScan
@testable import UnunuActions

// Sessions run inside a fixture with FixtureTrash and fake tools; capacity readings and snapshot counts are injected,
// the history lives in a folder inside the fixture.

// MARK: - Helpers

func capacity(_ available: Int64) -> VolumeCapacity {
    VolumeCapacity(path: "/test", mountPoint: "/test", volumeName: "Test", fileSystem: "apfs", totalBytes: 1_000_000_000_000,
                   availableBytes: available, availableForImportantUsageBytes: available + 5_000_000_000,
                   availableForOpportunisticUsageBytes: available, readAt: Date(timeIntervalSince1970: 1_800_000_000))
}

struct CapacityReadFailed: Error {}

/// Hands out the given readings in order; nil throws.
final class CapacityReadings: Sendable {
    private let readings: OSAllocatedUnfairLock<[Int64?]>
    init(_ readings: [Int64?]) { self.readings = OSAllocatedUnfairLock(initialState: readings) }
    func next(_ url: URL) throws -> VolumeCapacity {
        let value = readings.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        guard let value else { throw CapacityReadFailed() }
        return capacity(value)
    }
}

extension ExecFixture {
    var historyFolder: URL { URL(fileURLWithPath: rootPath + "/history", isDirectory: true) }
    var store: HistoryStore { HistoryStore(directory: historyFolder) }

    func session(_ readings: [Int64?] = [100_000_000_000, 100_000_000_000], snapshots: Int = 0) -> CleanSession {
        let capacities = CapacityReadings(readings)
        return CleanSession(executor: executor(), history: store, volume: URL(fileURLWithPath: rootPath),
                            readCapacity: { try capacities.next($0) }, snapshotCount: { snapshots })
    }
}

func runSession(_ session: CleanSession, _ plan: CleanPlan, cancellation: CleanCancellation? = nil,
                emptyTrashedItems: Bool = false, onEvent: (SessionEvent) -> Void = { _ in }) async -> [SessionEvent] {
    var events: [SessionEvent] = []
    for await event in session.run(plan, cancellation: cancellation, emptyTrashedItems: emptyTrashedItems) {
        events.append(event)
        onEvent(event)
    }
    return events
}

func entry(of events: [SessionEvent]) throws -> HistoryEntry {
    guard case .finished(let entry)? = events.last else { throw ExecTestError.noFinishedEvent }
    return entry
}

/// SHA-256 of every file at or below `path`, by relative path.
func contentHashes(_ path: String) throws -> [String: String] {
    func hash(_ file: String) throws -> String {
        SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: file))).map { String(format: "%02x", $0) }.joined()
    }
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return [:] }
    if !isDirectory.boolValue { return [".": try hash(path)] }
    var result: [String: String] = [:]
    let enumerator = FileManager.default.enumerator(atPath: path)
    while let relative = enumerator?.nextObject() as? String {
        guard FileManager.default.fileExists(atPath: path + "/" + relative, isDirectory: &isDirectory), !isDirectory.boolValue
        else { continue }
        result[relative] = try hash(path + "/" + relative)
    }
    return result
}

/// A synthetic run report with one item per (method, outcome, size).
func syntheticReport(_ items: [(PlannedMethod, ItemOutcome, Int64)]) -> CleanRunReport {
    let anyRule = rule("synthetic", stage: 3, fallback: .trash)
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let reports = items.enumerated().map { index, spec in
        ItemReport(item: PlanItem(selected: item(anyRule, "/Users/test/item-\(index)", size: spec.2), method: spec.0),
                   outcome: spec.1, startedAt: date, finishedAt: date)
    }
    let step = PlanStep(stage: 3, kind: .files, ruleId: "synthetic", items: reports.map(\.item))
    return CleanRunReport(steps: [StepReport(stepIndex: 0, step: step, command: nil, items: reports)], skippedBeforeRun: [],
                          startedAt: date, finishedAt: date, cancelled: false,
                          removedBytesEstimate: reports.reduce(0) { $0 + $1.item.allocatedSize })
}

func storedEntry(id: Int, at seconds: TimeInterval = 1_800_000_000) -> HistoryEntry {
    let date = Date(timeIntervalSince1970: seconds)
    return HistoryEntry(
        id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", id))!, startedAt: date,
        finishedAt: date.addingTimeInterval(1.5), cancelled: false, capacityBefore: capacity(1_000), capacityAfter: capacity(3_000),
        measuredGainBytes: 2_000, estimatedBytes: 2_500,
        items: [HistoryItem(id: UUID(uuidString: String(format: "00000000-0000-0000-0001-%012d", id))!, ruleId: "npm-cache", ruleName: "npm cache", path: "/Users/test/.npm/_cacache", allocatedSize: 2_500,
                            method: .trash, outcome: .trashed(trashPath: "/Users/test/.Trash/_cacache"),
                            trashPath: "/Users/test/.Trash/_cacache", restoredAt: date.addingTimeInterval(60))],
        explanations: [GainExplanation(reason: .inTrash, bytes: 2_500, plainText: "0.0 GB went to the Trash. It frees up when you empty the Trash.")])
}

func mode(_ path: String) -> mode_t {
    var info = stat()
    lstat(path, &info)
    return info.st_mode & 0o777
}

// MARK: - Session

@Test func sessionMeasuresTheGainAndSavesTheEntry() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan()
        let events = await runSession(fx.session([100_000_000_000, 150_000_000_000]), plan)
        let entry = try entry(of: events)
        #expect(entry.measuredGainBytes == 50_000_000_000)
        #expect(entry.capacityBefore.availableBytes == 100_000_000_000)
        #expect(entry.capacityAfter.availableBytes == 150_000_000_000)
        #expect(entry.estimatedBytes == plan.estimatedBytes)
        #expect(fx.store.load() == [entry])
        #expect(!events.contains { if case .failed = $0 { true } else { false } })
        #expect(events.dropLast().allSatisfy { if case .clean = $0 { true } else { false } })
        #expect(events.count >= plan.plannedItems.count * 2 + 2)
    }
}

@Test func historyItemsRecordWhatHappened() async throws {
    try await withExecFixture { fx in
        var plan = try await fx.plan()
        let never = rule("photos", safety: .never, stage: 4, fallback: ActionStep.none)
        plan.skipped.append(PlanItem(selected: item(never, fx.path("Pictures/photo.jpg")), method: .skipped(reason: "Never removed")))
        let entry = try entry(of: await runSession(fx.session(), plan))
        #expect(entry.items.count == plan.plannedItems.count + 1)
        func find(_ relative: String) -> HistoryItem? { entry.items.first { $0.path == fx.path(relative) } }

        let deleted = try #require(find("Desktop/projects/old-web/node_modules"))
        #expect(deleted.method == .delete && deleted.outcome == .deleted)
        #expect(deleted.regenerate == "npm install" && deleted.trashPath == nil && deleted.command == nil)

        let trashed = try #require(find("Downloads/Old-Installer.dmg"))
        #expect(trashed.method == .trash)
        #expect(trashed.outcome == .trashed(trashPath: fx.trash + "/Old-Installer.dmg"))
        #expect(trashed.trashPath == fx.trash + "/Old-Installer.dmg" && trashed.canPutBack)

        let command = try #require(find(".npm/_cacache"))
        #expect(command.method == .command && command.outcome == .commandSucceeded)
        #expect(command.command == fx.tools + "/npm cache clean --force")

        let skipped = try #require(find("Pictures/photo.jpg"))
        #expect(skipped.outcome == .skipped("Never removed"))
        #expect(entry.items.last == skipped)
        #expect(Set(entry.items.map(\.id)).count == entry.items.count)
    }
}

@Test func explanationsFollowTheNumbers() {
    let gb: Int64 = 1_000_000_000
    let trashed = HistoryEntry(report: syntheticReport([(.trash, .trashed(trashPath: "/t/a"), 2 * gb)]),
                               capacityBefore: capacity(100 * gb), capacityAfter: capacity(100 * gb), snapshotCount: 0)
    #expect(trashed.explanations == [GainExplanation(reason: .inTrash, bytes: 2 * gb,
                                                     plainText: "2.0 GB went to the Trash. It frees up when you empty the Trash.")])

    let snapshots = HistoryEntry(report: syntheticReport([(.delete, .deleted, gb)]),
                                 capacityBefore: capacity(100 * gb), capacityAfter: capacity(101 * gb), snapshotCount: 3)
    #expect(snapshots.explanations.map(\.reason) == [.snapshots])
    #expect(snapshots.explanations.first?.plainText == "Time Machine snapshots can still hold deleted files until macOS removes them.")

    let shared = HistoryEntry(report: syntheticReport([(.delete, .deleted, 10 * gb)]),
                              capacityBefore: capacity(100 * gb), capacityAfter: capacity(101 * gb), snapshotCount: 0)
    #expect(shared.explanations.map(\.reason) == [.sharedOrChanged])
    #expect(shared.explanations.first?.plainText == "Some files shared space with copies, or apps wrote new data during the clean.")
    #expect(shared.measuredGainBytes == gb)

    let more = HistoryEntry(report: syntheticReport([(.delete, .deleted, 10 * gb), (.trash, .trashed(trashPath: "/t/b"), gb)]),
                            capacityBefore: capacity(100 * gb), capacityAfter: capacity(112 * gb), snapshotCount: 0)
    #expect(!more.explanations.contains { $0.reason == .sharedOrChanged })
    #expect(more.explanations.map(\.reason) == [.inTrash])

    let all = HistoryEntry(report: syntheticReport([(.trash, .trashed(trashPath: "/t/c"), gb), (.delete, .deleted, 4 * gb)]),
                           capacityBefore: capacity(100 * gb), capacityAfter: capacity(100 * gb), snapshotCount: 1)
    #expect(all.explanations.map(\.reason) == [.inTrash, .snapshots, .sharedOrChanged])
}

// MARK: - Store

@Test func storeRoundTripsNewestFirstAndKeeps200() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = HistoryStore(directory: folder)
    #expect(store.load().isEmpty)

    let first = storedEntry(id: 1, at: 1_800_000_000.25), second = storedEntry(id: 2, at: 1_800_000_100)
    try store.append(first)
    try store.append(second)
    #expect(store.load() == [second, first])

    var changed = first
    changed.items[0].restoredAt = nil
    try store.update(changed)
    #expect(store.load() == [second, changed])
    #expect(throws: HistoryStoreError.entryNotFound) { try store.update(storedEntry(id: 999)) }

    for id in 3...201 { try store.append(storedEntry(id: id)) }
    let loaded = store.load()
    #expect(loaded.count == 200)
    #expect(loaded.first?.id == storedEntry(id: 201).id)
    #expect(!loaded.contains { $0.id == first.id })  // the oldest was dropped
    #expect(loaded.last?.id == second.id)

    let json = try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any]
    #expect(json?["schemaVersion"] as? Int == 1)
    let startedAt = ((json?["entries"] as? [[String: Any]])?.first?["startedAt"] as? String) ?? ""
    #expect(ISO8601DateFormatter().date(from: startedAt.replacingOccurrences(of: ".000", with: "")) != nil, "\(startedAt)")
}

private func corruptFileIsSetAside(_ contents: String) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = HistoryStore(directory: folder)
    try Data(contents.utf8).write(to: store.fileURL)

    let now = Date()
    let read = store.loadChecked(now: now)
    #expect(read.entries.isEmpty)
    #expect(read.setAside?.lastPathComponent == HistoryStore.unreadableName(now))
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    let aside = names.filter { $0.hasPrefix("history-unreadable-") && $0.hasSuffix(".json") }
    #expect(aside.count == 1, "\(names)")
    // Reading again sets nothing more aside.
    #expect(store.loadChecked().setAside == nil)
    #expect(!names.contains(HistoryStore.fileName))
    #expect(try String(contentsOfFile: folder.path + "/" + (aside.first ?? "?"), encoding: .utf8) == contents)

    try store.append(storedEntry(id: 7))
    #expect(store.load() == [storedEntry(id: 7)])
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == [HistoryStore.fileName, HistoryStore.lockName, aside[0]].sorted())
}

@Test func corruptFileIsKeptAside() throws {
    try corruptFileIsSetAside("{ this is not json")
}

@Test func otherSchemaVersionIsKeptAside() throws {
    try corruptFileIsSetAside(#"{ "schemaVersion": 2, "entries": [] }"#)
}

@Test func unreadableNameIsLocalMinutePrecise() {
    var calendar = Calendar(identifier: .gregorian)
    let zone = TimeZone(identifier: "Europe/Berlin")!
    calendar.timeZone = zone
    let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 9, minute: 7, second: 41))!
    #expect(HistoryStore.unreadableName(date, timeZone: zone) == "history-unreadable-2026-12-05-0907.json")
    #expect(HistoryStore.unreadableName(date, attempt: 2, timeZone: zone) == "history-unreadable-2026-12-05-0907-2.json")
}

@Test func secondUnreadableFileInTheSameMinuteGetsANumber() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = HistoryStore(directory: folder)
    let now = Date()
    try Data("first".utf8).write(to: store.fileURL)
    #expect(store.loadChecked(now: now).setAside?.lastPathComponent == HistoryStore.unreadableName(now))
    try Data("second".utf8).write(to: store.fileURL)
    #expect(store.loadChecked(now: now).setAside?.lastPathComponent == HistoryStore.unreadableName(now, attempt: 1))
    let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("history-unreadable-") }
    #expect(kept.count == 2)
}

@Test func filesArePrivateAndWritesLeaveNoTempFiles() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let folder = base.appendingPathComponent("Ununu")
    let store = HistoryStore(directory: folder)
    for id in 1...3 { try store.append(storedEntry(id: id)) }
    try store.update(storedEntry(id: 2))
    #expect(mode(folder.path) == 0o700)
    #expect(mode(store.fileURL.path) == 0o600)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == [HistoryStore.lockName, HistoryStore.fileName].sorted())
}

// MARK: - Put back

@Test func putBackRestoresTheOriginal() async throws {
    try await withExecFixture { fx in
        let cache = fx.path("Library/Caches/Google/Chrome/Default/Cache")
        let before = try contentHashes(cache)
        #expect(!before.isEmpty)
        let plan = try await fx.plan(only: ["chrome-cache"])
        let entry = try entry(of: await runSession(fx.session(), plan))
        let item = try #require(entry.items.first { $0.path == cache })
        #expect(!exists(cache) && exists(fx.trash + "/Cache"))

        let updated = try fx.store.putBack(itemId: item.id, in: entry.id)
        #expect(try contentHashes(cache) == before)
        #expect(!exists(fx.trash + "/Cache"))
        let restored = try #require(updated.items.first { $0.id == item.id })
        #expect(restored.restoredAt != nil && !restored.canPutBack)
        #expect(fx.store.load().first == updated)
    }
}

@Test func putBackRefusesWhatItCannotDoSafely() async throws {
    try await withExecFixture { fx in
        // npm is missing, so the npm cache goes to the Trash too.
        try FileManager.default.removeItem(atPath: fx.tools + "/npm")
        let plan = try await fx.plan(only: ["chrome-cache", "old-installers", "npm-cache", "stale-rust-target"])
        let entry = try entry(of: await runSession(fx.session(), plan))
        func id(_ relative: String) throws -> UUID { try #require(entry.items.first { $0.path == fx.path(relative) }).id }
        let store = fx.store

        // Already restored.
        _ = try store.putBack(itemId: try id("Downloads/Setup.pkg"), in: entry.id)
        #expect(throws: PutBackError.alreadyRestored) { try store.putBack(itemId: try id("Downloads/Setup.pkg"), in: entry.id) }

        // Original path taken: nothing moved, nothing overwritten.
        let dmg = fx.path("Downloads/Old-Installer.dmg")
        try Data("new file".utf8).write(to: URL(fileURLWithPath: dmg))
        #expect(throws: PutBackError.originalPathTaken) { try store.putBack(itemId: try id("Downloads/Old-Installer.dmg"), in: entry.id) }
        #expect(exists(fx.trash + "/Old-Installer.dmg"))
        #expect(try String(contentsOfFile: dmg, encoding: .utf8) == "new file")

        // Gone from the Trash.
        try FileManager.default.removeItem(atPath: fx.trash + "/_cacache")
        #expect(throws: PutBackError.missingFromTrash) { try store.putBack(itemId: try id(".npm/_cacache"), in: entry.id) }

        // Original folder gone.
        try FileManager.default.removeItem(atPath: fx.path("Library/Caches/Google/Chrome/Default"))
        #expect(throws: PutBackError.originalFolderMissing) {
            try store.putBack(itemId: try id("Library/Caches/Google/Chrome/Default/Cache"), in: entry.id)
        }
        #expect(exists(fx.trash + "/Cache"))

        // Deleted, never trashed.
        #expect(throws: PutBackError.notTrashed) { try store.putBack(itemId: try id("Desktop/projects/rusty/target"), in: entry.id) }

        // Only the successful put back was recorded.
        let saved = try #require(store.load().first)
        #expect(saved.items.filter { $0.restoredAt != nil }.map(\.path) == [fx.path("Downloads/Setup.pkg")])
    }
}

// MARK: - Session edge cases

@Test func cancelledRunStillWritesItsEntry() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan()
        let cancellation = CleanCancellation()
        let events = await runSession(fx.session(), plan, cancellation: cancellation) { event in
            if case .clean(.itemFinished) = event, !cancellation.isCancelled { cancellation.cancel() }
        }
        let entry = try entry(of: events)
        #expect(entry.cancelled)
        #expect(entry.items.contains { $0.outcome == .cancelled })
        #expect(fx.store.load().first == entry)
    }
}

@Test func unreadableCapacityAfterTheCleanIsExplained() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan(only: ["stale-rust-target"])
        let events = await runSession(fx.session([100_000_000_000, nil]), plan)
        let entry = try entry(of: events)
        #expect(entry.measuredGainBytes == 0)
        #expect(entry.capacityAfter == entry.capacityBefore)
        #expect(entry.explanations.map(\.plainText) == ["Free space could not be read after the clean"])
        #expect(fx.store.load() == [entry])
        #expect(!exists(fx.path("Desktop/projects/rusty/target")))
    }
}

@Test func unreadableCapacityBeforeTheCleanRunsNothing() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan(only: ["stale-rust-target"])
        let events = await runSession(fx.session([nil]), plan)
        #expect(events.count == 1)
        if case .failed(let message)? = events.first { #expect(message.contains("before the clean")) } else { Issue.record("no failed event") }
        #expect(exists(fx.path("Desktop/projects/rusty/target")))
        #expect(fx.store.load().isEmpty)
    }
}

@Test func sessionTouchesNothingOutsideThePlan() async throws {
    try await withExecFixture { fx in
        let kept = ["Documents", "Pictures", "Desktop/projects/old-web/src/index.js", "Library/pnpm/store",
                    "Desktop/projects/fresh-web", "Desktop/projects/old-web/package.json", "Movies", "Downloads/New-Installer.dmg"]
        let before = kept.map { tree(fx.path($0)) }
        let plan = try await fx.plan()
        _ = try entry(of: await runSession(fx.session(), plan))
        for (index, path) in kept.enumerated() {
            #expect(!before[index].isEmpty, "\(path)")
            #expect(tree(fx.path(path)) == before[index], "\(path) changed")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: fx.historyFolder.path).sorted() == [HistoryStore.lockName, HistoryStore.fileName].sorted())
    }
}

@Test func entriesStoreFinderFiguresAndItemKinds() {
    let gb: Int64 = 1_000_000_000
    var before = capacity(100 * gb), after = capacity(103 * gb)
    before.availableForImportantUsageBytes = 108 * gb
    after.availableForImportantUsageBytes = 110 * gb
    let entry = HistoryEntry(report: syntheticReport([(.delete, .deleted, 3 * gb)]), capacityBefore: before,
                             capacityAfter: after, snapshotCount: 0)
    // Finder's figures for display; the gain stays the strictly free difference.
    #expect(entry.finderFreeBefore == 108 * gb && entry.finderFreeAfter == 110 * gb)
    #expect(entry.measuredGainBytes == 3 * gb)
    #expect(entry.items.allSatisfy { $0.kind != nil })
    let unreadable = HistoryEntry(report: syntheticReport([(.delete, .deleted, gb)]), capacityBefore: before,
                                  capacityAfter: nil, snapshotCount: 0)
    #expect(unreadable.finderFreeBefore == 108 * gb && unreadable.finderFreeAfter == nil)
}

@Test func clearRemovesHistoryAndUnreadableFilesOnly() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-clear-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for name in ["history.json", "history-unreadable-2026-12-05-0907.json", "other.json"] {
        try Data("{}".utf8).write(to: folder.appendingPathComponent(name))
    }
    #expect(try HistoryStore(directory: folder).clear() == 2)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == [HistoryStore.lockName, "other.json"].sorted())
    #expect(HistoryStore.isHistoryFile("history.json") && !HistoryStore.isHistoryFile("history.json.tmp"))
}

// MARK: - Concurrent writers and Put back safety

/// Writers in parallel never lose an entry.
@Test func parallelWritersLoseNothing() throws {
    let folder = URL(fileURLWithPath: realPath(FileManager.default.temporaryDirectory.path) + "/ununu-history-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = HistoryStore(directory: folder)
    DispatchQueue.concurrentPerform(iterations: 40) { index in
        do { try store.append(storedEntry(id: index, at: 1_800_000_000 + Double(index))) } catch { Issue.record("\(error)") }
    }
    #expect(store.load().count == 40)
    #expect(Set(store.load().map(\.id)).count == 40)
}

/// When History cannot be saved after Put back, the item goes back into the Trash, so History stays true.
@Test func putBackUndoesTheMoveWhenHistoryCannotBeSaved() async throws {
    try await withExecFixture { fx in
        let cache = fx.path("Library/Caches/Google/Chrome/Default/Cache")
        let entry = try entry(of: await runSession(fx.session(), try await fx.plan(only: ["chrome-cache"])))
        let item = try #require(entry.items.first { $0.path == cache })
        chmod(fx.historyFolder.path, 0o500)
        defer { chmod(fx.historyFolder.path, 0o700) }
        #expect(throws: PutBackError.moveFailed("History could not be saved")) {
            try fx.store.putBack(itemId: item.id, in: entry.id)
        }
        #expect(!exists(cache) && exists(fx.trash + "/Cache"))
        chmod(fx.historyFolder.path, 0o700)
        #expect(try #require(fx.store.load().first?.items.first { $0.id == item.id }).canPutBack)
    }
}

/// Put back never moves through a folder that was swapped for a symlink.
@Test func putBackRefusesASymlinkOnTheWay() async throws {
    try await withExecFixture { fx in
        let cache = fx.path("Library/Caches/Google/Chrome/Default/Cache")
        let entry = try entry(of: await runSession(fx.session(), try await fx.plan(only: ["chrome-cache"])))
        let item = try #require(entry.items.first { $0.path == cache })
        let chrome = fx.path("Library/Caches/Google/Chrome")
        try FileManager.default.moveItem(atPath: chrome, toPath: chrome + "-elsewhere")
        try FileManager.default.createSymbolicLink(atPath: chrome, withDestinationPath: chrome + "-elsewhere")
        #expect(throws: (any Error).self) { try fx.store.putBack(itemId: item.id, in: entry.id) }
        #expect(exists(fx.trash + "/Cache"))
        #expect(!exists(chrome + "-elsewhere/Default/Cache"))
    }
}

/// The session passes Stop through: the running step finishes, no later step starts, and the entry says it was
/// stopped.
@Test func sessionStopAfterThisStepFinishesTheStep() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan()
        let firstStepPaths = Set(try #require(plan.steps.first).items.map(\.path))
        let cancellation = CleanCancellation()
        let events = await runSession(fx.session(), plan, cancellation: cancellation) { event in
            if case .clean(.itemFinished) = event { cancellation.stopAfterCurrentStep() }
        }
        let entry = try entry(of: events)
        #expect(entry.cancelled)
        #expect(!cancellation.isCancelled)  // Stop never hard-cancels
        let started = events.compactMap { event -> String? in
            if case .clean(.itemStarted(let item)) = event { item.path } else { nil }
        }
        // Items of later steps never start; every started item belongs to a step that began before the stop.
        #expect(!started.isEmpty)
        #expect(entry.items.filter { firstStepPaths.contains($0.path) }.allSatisfy { $0.outcome != .cancelled })
        #expect(entry.items.contains { $0.outcome == .cancelled })
    }
}
