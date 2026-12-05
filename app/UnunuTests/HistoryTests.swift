// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuActions
import UnunuRules
import UnunuScan

// History: the pure model, and Put back of a whole row with one conflict, using FixtureTrash in a temporary folder.
// The real Trash and the real history file are never touched.

private let gb: Int64 = 1_000_000_000

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// 2027-03-10 15:20 UTC.
private let now = utc.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 15, minute: 20))!

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private func capacity(_ available: Int64) -> VolumeCapacity {
    VolumeCapacity(path: "/t", mountPoint: "/t", volumeName: "T", fileSystem: "apfs", totalBytes: 1_000 * gb,
                   availableBytes: available, availableForImportantUsageBytes: available, availableForOpportunisticUsageBytes: available,
                   readAt: now)
}

private func item(_ ruleId: String, _ size: Int64, _ outcome: ItemOutcome, name: String = "Rule", path: String = "/x",
                  method: HistoryMethod = .trash, regenerate: String? = nil, command: String? = nil, restoredAt: Date? = nil,
                  emptied: Bool = false) -> HistoryItem {
    var trashPath: String?
    if case .trashed(let p) = outcome { trashPath = p }
    return HistoryItem(ruleId: ruleId, ruleName: name, path: path, allocatedSize: size, method: method, outcome: outcome,
                       trashPath: trashPath, regenerate: regenerate, command: command, restoredAt: restoredAt,
                       emptiedFromTrash: emptied)
}

private func entry(_ started: Date, gain: Int64, items: [HistoryItem] = [], cancelled: Bool = false,
                   explanations: [GainExplanation] = []) -> HistoryEntry {
    HistoryEntry(startedAt: started, finishedAt: started.addingTimeInterval(30), cancelled: cancelled,
                 capacityBefore: capacity(80 * gb), capacityAfter: capacity(80 * gb + gain), measuredGainBytes: gain,
                 estimatedBytes: max(0, gain), items: items, explanations: explanations)
}

// MARK: Left column

@Test func totalIgnoresNegativeGains() {
    let entries = [entry(now, gain: 5 * gb), entry(now, gain: -2 * gb), entry(now, gain: 3 * gb)]
    #expect(HistoryModel.totalFreed(entries) == 8 * gb)
    #expect(HistoryModel.gain(entries[1]) == 0)
}

@Test func sinceTexts() {
    #expect(HistoryModel.sinceText([entry(date(2027, 11, 18), gain: gb)], now: now, calendar: utc) == "in 1 clean on November 18")
    #expect(HistoryModel.sinceText([entry(date(2026, 11, 18), gain: gb)], now: now, calendar: utc) == "in 1 clean on November 18, 2026")
    let thisYear = [entry(date(2027, 3, 1), gain: gb), entry(date(2027, 1, 30), gain: gb), entry(date(2027, 2, 2), gain: gb)]
    #expect(HistoryModel.sinceText(thisYear, now: now, calendar: utc) == "over 3 cleans since January")
    let earlier = [entry(date(2027, 3, 1), gain: gb), entry(date(2026, 9, 30), gain: gb)]
    #expect(HistoryModel.sinceText(earlier, now: now, calendar: utc) == "over 2 cleans since September 2026")
    #expect(HistoryModel.sinceText([], now: now, calendar: utc) == "")
}

@Test func dateLines() {
    #expect(HistoryModel.dateLine(date(2027, 3, 10, 15, 20), now: now, calendar: utc) == "Today, 15:20")
    #expect(HistoryModel.dateLine(date(2027, 3, 9, 9, 10), now: now, calendar: utc) == "Yesterday, 09:10")
    #expect(HistoryModel.dateLine(date(2027, 1, 18, 9, 10), now: now, calendar: utc) == "January 18")
    #expect(HistoryModel.dateLine(date(2026, 11, 18, 9, 10), now: now, calendar: utc) == "November 18, 2026")
}

@Test func runSubLines() {
    let four = entry(now, gain: gb, items: [
        item("a", gb, .deleted), item("a", gb, .deleted), item("b", gb, .commandSucceeded), item("c", gb, .trashed(trashPath: "/t/c")),
        item("d", gb, .skipped("in use")),
    ])
    #expect(HistoryModel.runSubLine(four) == "4 items")
    #expect(HistoryModel.runSubLine(entry(now, gain: gb, items: [item("a", gb, .deleted)], cancelled: true)) == "1 item, stopped")
    let large = entry(now, gain: gb, items: [item(LargeFileTrash.ruleId, gb, .trashed(trashPath: "/t/x.mov"), name: "Large file")])
    #expect(HistoryModel.isLargeFileEntry(large))
    #expect(HistoryModel.runSubLine(large) == "1 large file")
}

@Test func emptyState() async {
    #expect(HistoryModel.emptyText == "No cleans yet. Everything Ununu removes will be listed here.")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-empty-\(UUID().uuidString)")
    let controller = await HistoryController(store: HistoryStore(directory: folder))
    await controller.load()
    await #expect(controller.loaded)
    await #expect(controller.entries.isEmpty)
    await #expect(controller.selected == nil)
}

// MARK: Right column

@Test func subLineForEveryState() {
    let inTrash: (String) -> Bool = { $0 == "/t/here" }
    func line(_ item: HistoryItem) -> String {
        HistoryModel.subLine(HistoryModel.state(item, trashExists: inTrash), now: now, calendar: utc)
    }
    #expect(line(item("npm", gb, .commandSucceeded, method: .command, command: "/opt/homebrew/bin/npm cache clean --force"))
            == "Cleaned by npm")
    #expect(line(item("nm", gb, .deleted, method: .delete, regenerate: "npm install")) == "Removed directly. To get it back: npm install")
    #expect(line(item("nm", gb, .deleted, method: .delete)) == "Removed directly")
    #expect(line(item("x", gb, .trashed(trashPath: "/t/here"))) == "In the Trash")
    #expect(line(item("x", gb, .trashed(trashPath: "/t/here"), emptied: true)) == "Moved to the Trash and emptied")
    #expect(line(item("x", gb, .trashed(trashPath: "/t/gone"))) == "Emptied from the Trash")
    #expect(line(item("x", gb, .trashed(trashPath: "/t/gone"), restoredAt: now.addingTimeInterval(-10))) == "Put back just now")
    #expect(line(item("x", gb, .trashed(trashPath: "/t/gone"), restoredAt: now.addingTimeInterval(-300))) == "Put back 5 minutes ago")
    #expect(line(item("x", gb, .failed("Could not move it"))) == "Could not move it")
    #expect(line(item("x", gb, .skipped("Xcode is open"))) == "Xcode is open")
    #expect(line(item("x", gb, .cancelled)) == HistoryModel.cancelledReason)
}

@Test func itemRowsAggregatePerRule() {
    let run = entry(now, gain: gb, items: [
        item("node", 2 * gb, .deleted, name: "Stale node_modules", method: .delete, regenerate: "npm install"),
        item("node", 3 * gb, .deleted, name: "Stale node_modules", method: .delete, regenerate: "npm install"),
        item("node", gb, .skipped("In use"), name: "Stale node_modules"),
        item("npm", 8 * gb, .commandSucceeded, name: "npm cache", method: .command, command: "/usr/bin/npm cache clean"),
        item("xcode", 4 * gb, .trashed(trashPath: "/t/here"), name: "Xcode build data"),
    ])
    let rows = HistoryModel.rows(run, categories: ["node": .developer, "npm": .developer], trashExists: { $0 == "/t/here" })
    #expect(rows.map(\.name) == ["npm cache", "Stale node_modules (2 folders)", "Xcode build data", "Stale node_modules"])
    #expect(rows[1].bytes == 5 * gb)
    #expect(rows[0].icon == .category(.developer))
    #expect(rows[2].icon == .unknown)
    #expect(rows[2].canPutBack && !rows[0].canPutBack)
    #expect(rows[3].notCleaned)

    let large = entry(now, gain: gb, items: [item(LargeFileTrash.ruleId, gb, .trashed(trashPath: "/t/here"), name: "Large file",
                                                  path: "/Users/me/Movies/Render.mov")])
    let largeRows = HistoryModel.rows(large, categories: [:], trashExists: { _ in true })
    #expect(largeRows.first?.name == "Render.mov")
    #expect(largeRows.first?.icon == .largeFile(.movie))
}

@Test func measuredLine() {
    var run = entry(now, gain: 28_400_000_000)
    run.capacityBefore = capacity(83_200_000_000)
    run.capacityAfter = capacity(111_600_000_000)
    #expect(HistoryModel.measuredLine(run) == "Measured on your disk: 83.2 GB free before, 111.6 GB after.")
}

// MARK: Put back

private func realPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}

@MainActor
@Test func putBackWholeRowWithOneConflict() async throws {
    let made = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-putback-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
    let root = realPath(made.path)
    defer { try? FileManager.default.removeItem(atPath: root) }
    let caches = root + "/home/Library/Caches"
    try FileManager.default.createDirectory(atPath: caches, withIntermediateDirectories: true)
    let trash = FixtureTrash(trashFolder: root + "/FixtureTrash")
    var items: [HistoryItem] = []
    for name in ["a", "b", "c"] {
        let path = caches + "/" + name
        try Data(repeating: 1, count: 4096).write(to: URL(fileURLWithPath: path))
        let trashed = try trash.moveToTrash(path)
        items.append(item("caches", 4096, .trashed(trashPath: trashed), name: "App caches", path: path))
    }
    // Something new appears at b's old place.
    try Data("new".utf8).write(to: URL(fileURLWithPath: caches + "/b"))

    let store = HistoryStore(directory: URL(fileURLWithPath: root + "/history"))
    let run = entry(now, gain: 12_288, items: items)
    try store.append(run)
    let controller = HistoryController(store: store)
    var putBackCalls = 0
    controller.onPutBack = { putBackCalls += 1 }
    await controller.load()
    #expect(controller.selected?.id == run.id, "the newest entry is selected")
    let totalBefore = HistoryModel.totalFreed(controller.entries)

    let row = try #require(HistoryModel.rows(run, categories: [:]).first)
    #expect(row.putBackIds.count == 3)
    await controller.putBack(row, in: run)

    #expect(FileManager.default.fileExists(atPath: caches + "/a"))
    #expect(FileManager.default.fileExists(atPath: caches + "/c"))
    #expect(try String(contentsOfFile: caches + "/b", encoding: .utf8) == "new", "nothing is overwritten")
    #expect(controller.errors[row.id] == ["Something new is already at \(caches)/b, so it was left in the Trash."])
    #expect(putBackCalls == 1)
    #expect(HistoryModel.totalFreed(controller.entries) == totalBefore, "the total is history")

    let updated = try #require(controller.selected)
    let after = try #require(HistoryModel.rows(updated, categories: [:]).first)
    #expect(HistoryModel.subLine(after.state, now: Date()) == "Put back just now")
    #expect(after.putBackIds.count == 1, "b is still in the Trash and can be tried again")
    #expect(updated.items.filter { $0.restoredAt != nil }.count == 2)
}

@MainActor
@Test func showHistorySelectsTheRun() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-select-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = HistoryStore(directory: folder)
    let older = entry(date(2027, 1, 2), gain: gb), newer = entry(date(2027, 3, 1), gain: gb)
    try store.append(older)
    try store.append(newer)
    let controller = HistoryController(store: store)
    controller.open(selecting: older.id)
    await controller.load()
    #expect(controller.selected?.id == older.id)
    controller.open()
    await controller.load()
    #expect(controller.selected?.id == newer.id)
}
