// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuActions
import UnunuSafety
import UnunuScan

// Large files: the pure model, and the controller on a temporary home with FixtureTrash. The real Trash and the real
// home folder are never touched.

private let mb: Int64 = 1_000_000
private let gb: Int64 = 1_000_000_000
private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400

private func file(_ path: String, _ size: Int64, _ lastUse: LastUse? = nil, type: String? = nil,
                  folder: Bool = false) -> LargeFile {
    LargeFile(path: path, name: (path as NSString).lastPathComponent, allocatedSize: size, lastUse: lastUse, contentType: type,
              isFolder: folder)
}

// MARK: Views

@Test func largeViewAtOneGBIsOneGBAndUpLargestFirst() {
    let all = [file("/h/a.mov", 999 * mb), file("/h/b.mov", gb), file("/h/c.iso", 3 * gb), file("/h/d.zip", 2 * gb)]
    let shown = LargeFilesModel.files(all, view: .large, size: .over1GB, now: now)
    #expect(shown.map(\.name) == ["c.iso", "d.zip", "b.mov"])
    #expect(LargeFilesModel.total(shown) == 6 * gb)
    #expect(LargeFilesModel.countText(shown.count) == "in 3 files")
    #expect(LargeFilesModel.countText(1) == "in 1 file")
}

@Test func notOpenedInAYearView() {
    let all = [
        file("/h/old.mov", 200 * mb, LastUse(.opened, now.addingTimeInterval(-400 * day))),
        file("/h/recent.mov", 5 * gb, LastUse(.opened, now.addingTimeInterval(-100 * day))),
        file("/h/edge.mov", 200 * mb, LastUse(.opened, now.addingTimeInterval(-365 * day))),
        file("/h/added.iso", 150 * mb, LastUse(.added, now.addingTimeInterval(-800 * day))),
        file("/h/created.zip", 300 * mb, LastUse(.created, now.addingTimeInterval(-500 * day))),
        file("/h/changed.bin", 9 * gb, LastUse(.changed, now.addingTimeInterval(-30 * day))),
        file("/h/changed-old.bin", 2 * gb, LastUse(.changed, now.addingTimeInterval(-370 * day))),
        file("/h/no-date.bin", 9 * gb, nil),
        file("/h/small.mov", 99 * mb, LastUse(.added, now.addingTimeInterval(-900 * day))),
    ]
    let shown = LargeFilesModel.files(all, view: .notOpenedInAYear, now: now)
    #expect(shown.map(\.name) == ["changed-old.bin", "created.zip", "old.mov", "added.iso"],
            "over 365 days by the open date or else the fallback, 100 MB and up")
}

@Test func ruleMatchesAreLeftOut() {
    let all = [file("/h/Downloads/old.dmg", 2 * gb), file("/h/Projects/app/node_modules/big.bin", 2 * gb),
               file("/h/Movies/keep.mov", 2 * gb)]
    let shown = LargeFilesModel.files(all, view: .large, size: .over1GB, matchPaths: ["/h/Downloads/old.dmg", "/h/Projects/app/node_modules"],
                                      now: now)
    #expect(shown.map(\.name) == ["keep.mov"])
    #expect(!LargeFilesModel.isUnderMatch("/h/Projects/app/node_modules2/x", ["/h/Projects/app/node_modules"]))
}

@Test func largeViewFiltersAtEachSize() {
    let all = [file("/h/a.bin", 99 * mb), file("/h/b.bin", 100 * mb), file("/h/c.bin", 499 * mb), file("/h/d.bin", 500 * mb),
               file("/h/e.bin", 999 * mb), file("/h/f.bin", gb)]
    #expect(LargeFilesModel.files(all, view: .large, size: .over100MB, now: now).map(\.name) == ["f.bin", "e.bin", "d.bin", "c.bin", "b.bin"])
    #expect(LargeFilesModel.files(all, view: .large, size: .over500MB, now: now).map(\.name) == ["f.bin", "e.bin", "d.bin"])
    #expect(LargeFilesModel.files(all, view: .large, size: .over1GB, now: now).map(\.name) == ["f.bin"])
    // The default is 500 MB.
    #expect(LargeFilesModel.files(all, view: .large, now: now).map(\.name) == ["f.bin", "e.bin", "d.bin"])
    // Not opened in a year keeps its 100 MB floor whatever the choice.
    let old = all.map { var f = $0; f.lastUse = LastUse(.opened, now.addingTimeInterval(-400 * day)); return f }
    for size in LargeFilesSize.allCases {
        #expect(LargeFilesModel.files(old, view: .notOpenedInAYear, size: size, now: now).count == 5)
    }
}

@Test func viewTexts() {
    #expect(LargeFilesView.large.title == "Large")
    #expect(LargeFilesView.notOpenedInAYear.title == "Not opened in a year")
    #expect(LargeFilesSize.allCases.map(\.title) == ["Over 100 MB", "Over 500 MB", "Over 1 GB"])
    #expect(LargeFilesView.large.subText(.over500MB) == "Your own files over 500 MB. Ununu only shows them and never selects them for you.")
    #expect(LargeFilesView.large.subText(.over1GB) == "Your own files over 1 GB. Ununu only shows them and never selects them for you.")
    #expect(LargeFilesView.notOpenedInAYear.emptyText(.over1GB) == "Nothing over 100 MB that you have not opened in a year.")
    #expect(LargeFilesView.large.emptyText(.over100MB) == "No files over 100 MB in your home folder.")
    for view in LargeFilesView.allCases {
        for size in LargeFilesSize.allCases {
            #expect(!view.subText(size).contains("\u{2014}") && !view.emptyText(size).contains("\u{2014}"))
        }
    }
}

// MARK: Rows

@Test func whenTexts() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    func ago(months: Int, days: Int = 0) -> Date {
        calendar.date(byAdding: DateComponents(month: -months, day: -days), to: now)!
    }
    func when(_ use: LastUse?) -> String { LargeFilesModel.whenText(use, now: now, calendar: calendar) }
    #expect(when(LastUse(.opened, ago(months: 8))) == "Opened 8 months ago")
    #expect(when(LastUse(.opened, ago(months: 12))) == "Opened 1 year ago")
    #expect(when(LastUse(.opened, ago(months: 12, days: 20))) == "Opened 1 year ago")
    #expect(when(LastUse(.opened, ago(months: 14))) == "Opened 14 months ago")
    #expect(when(LastUse(.opened, ago(months: 24))) == "Opened 2 years ago")
    #expect(when(LastUse(.opened, ago(months: 40))) == "Opened 3 years ago")
    #expect(when(LastUse(.opened, ago(months: 1))) == "Opened 1 month ago")
    #expect(when(LastUse(.opened, ago(months: 0, days: 5))) == "Opened 5 days ago")
    #expect(when(LastUse(.opened, ago(months: 0, days: 1))) == "Opened yesterday")
    #expect(when(LastUse(.opened, now)) == "Opened today")
    // Fallbacks and their labels.
    #expect(when(LastUse(.added, ago(months: 26))) == "Added 2 years ago")
    #expect(when(LastUse(.created, ago(months: 14))) == "Added 14 months ago")
    #expect(when(LastUse(.changed, ago(months: 3))) == "Changed 3 months ago")
    #expect(when(nil) == "")
}

@Test func fallbackDatesPickTheNewest() {
    let old = now.addingTimeInterval(-800 * day), recent = now.addingTimeInterval(-10 * day)
    // Changed recently: never looks old, whatever the added date.
    let changed = LastUse.pick(opened: nil, added: old, created: old, modified: recent)
    #expect(LargeFilesModel.whenText(changed, now: now).hasPrefix("Changed"))
    #expect(!LargeFilesModel.notUsedInAYear(changed, now: now))
    let added = LastUse.pick(opened: nil, added: recent, created: old, modified: old)
    #expect(LargeFilesModel.whenText(added, now: now).hasPrefix("Added"))
    let created = LastUse.pick(opened: nil, added: nil, created: old, modified: old.addingTimeInterval(-day))
    #expect(LargeFilesModel.whenText(created, now: now).hasPrefix("Added"))
    #expect(LargeFilesModel.notUsedInAYear(created, now: now))
    let opened = LastUse.pick(opened: old, added: recent, created: recent, modified: recent)
    #expect(LargeFilesModel.whenText(opened, now: now).hasPrefix("Opened"))
    #expect(LargeFilesModel.notUsedInAYear(opened, now: now))
}

@Test func iconsByType() {
    #expect(LargeFilesModel.icon(for: file("/h/a.mov", gb, type: "com.apple.quicktime-movie")) == .movie)
    #expect(LargeFilesModel.icon(for: file("/h/a.mp4", gb)) == .movie)
    #expect(LargeFilesModel.icon(for: file("/h/a.wav", gb, type: "com.microsoft.waveform-audio")) == .music)
    #expect(LargeFilesModel.icon(for: file("/h/a.heic", gb, type: "public.heic")) == .photo)
    #expect(LargeFilesModel.icon(for: file("/h/a.iso", gb, type: "public.iso-image")) == .disc)
    #expect(LargeFilesModel.icon(for: file("/h/a.dmg", gb, type: "com.apple.disk-image-udif")) == .disc)
    #expect(LargeFilesModel.icon(for: file("/h/a.img", gb)) == .disc)
    #expect(LargeFilesModel.icon(for: file("/h/a.zip", gb, type: "public.zip-archive")) == .fileZip)
    #expect(LargeFilesModel.icon(for: file("/h/a.tar.gz", gb)) == .fileZip)
    #expect(LargeFilesModel.icon(for: file("/h/Windows 11 ARM.vhdx", gb)) == .deviceDesktop)
    #expect(LargeFilesModel.icon(for: file("/h/disk.qcow2", gb)) == .deviceDesktop)
    #expect(LargeFilesModel.icon(for: file("/h/Windows.pvm", gb, folder: true)) == .deviceDesktop)
    #expect(LargeFilesModel.icon(for: file("/h/data.bin", gb)) == .file)
    #expect(LargeFilesModel.icon(for: file("/h/model.safetensors", gb)) == .file)
}

@Test func folderText() {
    #expect(LargeFilesModel.folderText("/Users/me/Movies/Renders/Final.mov", home: "/Users/me") == "~/Movies/Renders")
    #expect(LargeFilesModel.folderText("/Users/me/big.iso", home: "/Users/me") == "~")
}

// MARK: Controller

private func realPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// A temporary home with a few files, FixtureTrash and a history folder, all removed afterwards.
private struct TempHome {
    let root: String
    var home: String { root + "/home" }
    var trash: String { root + "/FixtureTrash" }
    var history: HistoryStore { HistoryStore(directory: URL(fileURLWithPath: root + "/history")) }

    init() throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-large-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        root = realPath(made.path)
        try FileManager.default.createDirectory(atPath: root + "/home", withIntermediateDirectories: true)
    }

    func write(_ relative: String, size: Int) throws {
        let path = home + "/" + relative
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 1, count: size).write(to: URL(fileURLWithPath: path))
    }

    func remove() { try? FileManager.default.removeItem(atPath: root) }

    @MainActor
    func controller(fullDiskAccess: Bool = true) -> LargeFilesController {
        let home = self.home, trash = self.trash, history = self.history
        let capacity = VolumeCapacity(path: "/t", mountPoint: "/t", volumeName: "T", fileSystem: "apfs", totalBytes: 1_000_000_000_000,
                                      availableBytes: 100_000_000_000, availableForImportantUsageBytes: 100_000_000_000,
                                      availableForOpportunisticUsageBytes: 100_000_000_000, readAt: now)
        return LargeFilesController(
            makeFinder: { excluded in
                LargeFileFinder(home: home, excludedPaths: excluded, minimumBytes: 1_000_000, maxConcurrency: 2,
                                dates: { _ in LargeFileFinder.FileDates(modified: now) })
            },
            mover: LargeFileTrash(fileOps: FixtureTrash(trashFolder: trash), history: history,
                                  safetyGuard: SafetyGuard(home: URL(fileURLWithPath: home)), volume: URL(fileURLWithPath: home),
                                  readCapacity: { _ in capacity }, snapshotCount: { 0 }),
            hasFullDiskAccess: { fullDiskAccess })
    }
}

@MainActor
private func waitUntilDone(_ controller: LargeFilesController) async throws {
    let deadline = Date().addingTimeInterval(20)
    while controller.isSearching && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
}

@MainActor
@Test func controllerSearchesOnFirstOpenOnly() async throws {
    let temp = try TempHome()
    defer { temp.remove() }
    try temp.write("Movies/a.mov", size: 3_000_000)
    try temp.write("Downloads/b.iso", size: 2_000_000)
    try temp.write("Downloads/small.txt", size: 10_000)
    try temp.write("Matched/c.bin", size: 2_000_000)
    let controller = temp.controller(fullDiskAccess: false)
    #expect(controller.needsSearch(now: Date()))

    controller.appear(excludedPaths: [temp.home + "/Matched"])
    #expect(controller.isSearching)
    try await waitUntilDone(controller)
    #expect(controller.phase == .done)
    #expect(controller.files.map(\.name) == ["a.mov", "b.iso"])
    #expect(controller.knownPaths == Set(controller.files.map(\.path)))
    #expect(controller.filesLookedAt >= 3)
    #expect(controller.incomplete, "no Full Disk Access")
    #expect(controller.selectedPath == nil, "nothing is selected for the user")

    // Opening again within 10 minutes does not search.
    controller.appear(excludedPaths: [])
    #expect(!controller.isSearching)
    // Older than 10 minutes, or after a clean, it does.
    #expect(controller.needsSearch(now: Date().addingTimeInterval(601)))
    #expect(!controller.needsSearch(now: Date().addingTimeInterval(599)))
    controller.markStale()
    #expect(controller.needsSearch(now: Date()))
}

@MainActor
@Test func controllerLeavingCancelsTheSearch() async throws {
    let temp = try TempHome()
    defer { temp.remove() }
    for i in 0..<400 { try FileManager.default.createDirectory(atPath: temp.home + "/F/\(i)/a/b/c", withIntermediateDirectories: true) }
    let controller = temp.controller()
    controller.appear(excludedPaths: [])
    #expect(controller.isSearching)
    let stopped = controller.disappear()
    #expect(controller.phase == .idle)
    // The cancelled search has ended; its late result was ignored.
    await stopped?.value
    #expect(controller.phase == .idle)
    #expect(controller.files.isEmpty)
    #expect(controller.needsSearch(now: Date()))
}

@MainActor
@Test func controllerSelectionIsOneRow() async throws {
    let controller = try TempHome().controller()
    controller.toggleSelection("/a")
    #expect(controller.selectedPath == "/a")
    controller.toggleSelection("/b")
    #expect(controller.selectedPath == "/b")
    controller.toggleSelection("/b")
    #expect(controller.selectedPath == nil)
    controller.toggleSelection("/a")
    controller.clearSelection()
    #expect(controller.selectedPath == nil)
}

@MainActor
@Test func controllerMovesOneFileToTheFixtureTrash() async throws {
    let temp = try TempHome()
    defer { temp.remove() }
    try temp.write("Movies/a.mov", size: 3_000_000)
    try temp.write("Movies/b.mov", size: 2_000_000)
    let controller = temp.controller()
    var moved = 0
    controller.onMoved = { moved += 1 }
    controller.appear(excludedPaths: [])
    try await waitUntilDone(controller)
    let first = try #require(controller.files.first)
    controller.toggleSelection(first.path)

    await controller.moveToTrash(first)
    #expect(controller.files.map(\.name) == ["b.mov"])
    #expect(controller.selectedPath == nil)
    #expect(controller.errors.isEmpty, "\(controller.errors)")
    #expect(moved == 1)
    #expect(FileManager.default.fileExists(atPath: temp.trash + "/a.mov"))
    #expect(!FileManager.default.fileExists(atPath: first.path))
    let entry = try #require(temp.history.load().first)
    #expect(entry.items.map(\.ruleId) == ["large-file"])
    #expect(entry.items.first?.ruleName == "Large file")
    #expect(entry.items.first?.method == .trash)

    // Trying the same file again: it is no longer one this search returned, so the row would stay with a reason.
    await controller.moveToTrash(first)
    #expect(controller.errors[first.path] == LargeFileTrash.Refusal.notFoundThisSession.description)
    #expect(temp.history.load().count == 1)
}

@MainActor
@Test func controllerShowsWhyAMoveFailed() async throws {
    let temp = try TempHome()
    defer { temp.remove() }
    try temp.write("Movies/a.mov", size: 3_000_000)
    let controller = temp.controller()
    controller.appear(excludedPaths: [])
    try await waitUntilDone(controller)
    let found = try #require(controller.files.first)
    try FileManager.default.removeItem(atPath: found.path)

    await controller.moveToTrash(found)
    #expect(controller.files.count == 1, "the row stays")
    #expect(controller.errors[found.path] == "This file no longer exists")
    #expect(temp.history.load().isEmpty)
}
