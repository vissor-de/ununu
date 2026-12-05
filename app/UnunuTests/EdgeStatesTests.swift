// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuActions
import UnunuRules
import UnunuSafety
import UnunuScan

private let gb: Int64 = 1_000_000_000
private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func matched(_ id: String, safety: SafetyLevel = .safe, inUse: InUseState = .free, bytes: Int64 = gb,
                     action: RuleAction = RuleAction(preferred: .trash)) -> MatchedItem {
    let rule = Rule(id: id, name: id, category: .developer, explain: "e", after: "a", safety: safety, stage: 1,
                    source: "test", match: .path(PathMatch(paths: ["~/\(id)"])), action: action)
    let result = RuleMatchResult(ruleId: id, path: "/Users/test/\(id)", kind: .folder, allocatedSize: bytes,
                                 fileCount: 1, newestModification: nil, fullyReadable: true)
    return MatchedItem(result: result, rule: rule, inUse: inUse)
}

private func capacity(total: Int64 = 500 * gb, free: Int64) -> VolumeCapacity {
    VolumeCapacity(path: "/", mountPoint: "/", volumeName: "Data", fileSystem: "apfs", totalBytes: total,
                   availableBytes: free, availableForImportantUsageBytes: free,
                   availableForOpportunisticUsageBytes: free, readAt: now)
}

private let inUse = InUseState.inUse([.appRunning(name: "Xcode")])

@Suite struct NoticePriorityTests {
    @Test func scanFailedBeatsAccessBeatsAlmostFull() {
        let last = now.addingTimeInterval(-600)
        #expect(EdgeStates.notice(for: .overview, scanFailedShowing: last, fullDiskAccess: .denied, freeBytes: gb,
                                  totalBytes: 500 * gb) == .scanFailed(lastScan: last))
        #expect(EdgeStates.notice(for: .overview, scanFailedShowing: nil, fullDiskAccess: .denied, freeBytes: gb,
                                  totalBytes: 500 * gb) == .noFullDiskAccess)
        #expect(EdgeStates.notice(for: .overview, scanFailedShowing: nil, fullDiskAccess: .granted, freeBytes: gb,
                                  totalBytes: 500 * gb) == .almostFull(freeBytes: gb))
        #expect(EdgeStates.notice(for: .overview, scanFailedShowing: nil, fullDiskAccess: .granted, freeBytes: 80 * gb,
                                  totalBytes: 500 * gb) == nil)
    }

    @Test func eachScreenGetsOnlyItsNotices() {
        let last = now.addingTimeInterval(-600)
        // Almost full is Overview only.
        for screen in [EdgeStates.Screen.cleanable, .spaceMap, .largeFiles] {
            #expect(EdgeStates.notice(for: screen, scanFailedShowing: nil, fullDiskAccess: .granted, freeBytes: gb,
                                      totalBytes: 500 * gb) == nil)
            #expect(EdgeStates.notice(for: screen, scanFailedShowing: nil, fullDiskAccess: .denied, freeBytes: gb,
                                      totalBytes: 500 * gb) == .noFullDiskAccess)
        }
        // Scan failed shows where the disk scan is shown; elsewhere the next notice in line wins.
        #expect(EdgeStates.notice(for: .spaceMap, scanFailedShowing: last, fullDiskAccess: .denied, freeBytes: nil,
                                  totalBytes: nil) == .scanFailed(lastScan: last))
        #expect(EdgeStates.notice(for: .cleanable, scanFailedShowing: last, fullDiskAccess: .denied, freeBytes: nil,
                                  totalBytes: nil) == .noFullDiskAccess)
        // Unknown or not yet read is not "missing".
        #expect(EdgeStates.notice(for: .largeFiles, scanFailedShowing: nil, fullDiskAccess: .unknown, freeBytes: nil,
                                  totalBytes: nil) == nil)
        #expect(EdgeStates.notice(for: .largeFiles, scanFailedShowing: nil, fullDiskAccess: nil, freeBytes: nil,
                                  totalBytes: nil) == nil)
    }

    @Test func copyIconsAndButtons() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let failed = Notice.scanFailed(lastScan: now.addingTimeInterval(-300))
        #expect(failed.text(now: now, calendar: calendar) == "The last scan could not finish. Showing the scan from 5 minutes ago.")
        #expect(failed.icon == .alertCircle)
        #expect(failed.actionTitle == "Try again")
        #expect(Notice.noFullDiskAccess.text(now: now) == "Ununu cannot see every folder, so sizes may be lower than they really are.")
        #expect(Notice.noFullDiskAccess.icon == .lock)
        #expect(Notice.noFullDiskAccess.actionTitle == "Allow Full Disk Access")
        #expect(Notice.almostFull(freeBytes: 3_480_000_000).text(now: now) == "Only 3.4 GB free. macOS needs some room to work well.")
        #expect(Notice.almostFull(freeBytes: 0).icon == .alertTriangle)
        #expect(Notice.almostFull(freeBytes: 0).actionTitle == "See what can go")
        let history = Notice.historyUnreadable(file: "/x/history-unreadable-2026-12-05-0907.json")
        #expect(history.text(now: now) == "Older history could not be read. It was kept as a file in Ununu's folder.")
        #expect(history.icon == .alertCircle)
        #expect(history.actionTitle == "Show in Finder")
    }

    @Test func noFearWords() {
        let notices: [Notice] = [.scanFailed(lastScan: now), .noFullDiskAccess, .almostFull(freeBytes: gb),
                                 .historyUnreadable(file: "/x")]
        let texts = notices.map { $0.text(now: now) + " " + $0.actionTitle } + [
            EdgeStates.scanFailedTitle, EdgeStates.rulesFailedTitle, EdgeStates.rulesFailedLine,
            EdgeStates.tidyTitle, EdgeStates.tidyHint, EdgeStates.tidySubtitle(gb), EdgeStates.freeOnDiskLine(gb),
        ]
        for text in texts {
            for word in ["critical", "danger", "risk", "junk", "\u{2014}"] {
                #expect(!text.lowercased().contains(word), "\(text)")
            }
        }
    }
}

@Suite struct AlmostFullTests {
    @Test func fiveGigabytesBothSides() {
        // 2% of 100 GB is 2 GB, so only the 5 GB rule decides here.
        #expect(EdgeStates.isAlmostFull(freeBytes: 5 * gb - 1, totalBytes: 100 * gb))
        #expect(!EdgeStates.isAlmostFull(freeBytes: 5 * gb, totalBytes: 100 * gb))
    }

    @Test func twoPercentBothSides() {
        // 2% of 1 TB is 20 GB, above 5 GB, so the 2% rule decides.
        #expect(EdgeStates.isAlmostFull(freeBytes: 20 * gb - 1, totalBytes: 1_000 * gb))
        #expect(!EdgeStates.isAlmostFull(freeBytes: 20 * gb, totalBytes: 1_000 * gb))
    }

    @Test func noDiskNoNotice() {
        #expect(!EdgeStates.isAlmostFull(freeBytes: 0, totalBytes: 0))
    }

    @Test func freeSpaceNeverRoundsUp() {
        #expect(EdgeStates.freeText(4_999_999_999) == "4.9 GB")
        #expect(EdgeStates.freeText(83_249_000_000) == "83.2 GB")
        #expect(EdgeStates.freeText(999_999_999) == "999 MB")
        #expect(EdgeStates.freeText(5 * gb) == "5.0 GB")
    }
}

@Suite struct NothingToCleanTests {
    @Test func overviewValues() {
        let metrics = OverviewMetrics(capacity: capacity(free: 83_249_000_000), matches: [matched("a", inUse: inUse)])
        #expect(metrics.readyToFreeBytes == 0)
        #expect(EdgeStates.isNothingToClean(hasMatched: true, readyToFreeBytes: metrics.readyToFreeBytes, rulesFailed: false))
        #expect(!EdgeStates.isNothingToClean(hasMatched: false, readyToFreeBytes: 0, rulesFailed: false))
        #expect(!EdgeStates.isNothingToClean(hasMatched: true, readyToFreeBytes: 1, rulesFailed: false))

        let usedFraction = Double(metrics.usedBytes) / Double(metrics.totalBytes)
        let dial = EdgeStates.tidyDial(usedFraction: usedFraction, freeBytes: metrics.freeBytes)
        // The green check and "Your Mac is tidy" in place of the number, the free space rounded down under it.
        #expect(dial.tidy)
        #expect(dial.state == .done)
        #expect(EdgeStates.tidyTitle == "Your Mac is tidy")
        #expect(dial.subtitle == "83.2 GB free on your disk")
        // Used and free ticks only, and no lavender end dot.
        let tints = Set((0..<DialModel.tickCount).map { dial.tick($0).tint })
        #expect(tints == [.used, .free])
        #expect(!dial.showsEndDot)
        // The legend: Used and Free; the hint in place of Review and clean.
        #expect(metrics.usedLegend == "Used 416.7 GB")  // 416.75 GB, truncated
        #expect(metrics.freeLegend == "Free 83.2 GB")
        #expect(EdgeStates.tidyHint == "Nothing to clean right now. Ununu checks again on every scan.")
        // Category rows: the library's categories in the Overview order, at most six, each with the check.
        #expect(EdgeStates.tidyCategories([], limit: 6) == [.developer, .downloads, .apps, .aiTools, .leftovers, .creative])
        #expect(EdgeStates.tidyCategories([.system, .apps, .developer], limit: 6) == [.developer, .apps, .system])
        #expect(Set(EdgeStates.categoryOrder) == Set(RuleCategory.allCases))
    }

    @Test func endDotOnlyWithACleanablePart() {
        let done = DialModel(state: .done, usedFraction: 0.8, cleanableStart: 0.7, cleanableFraction: 0.1,
                             scannedFraction: 1, bytes: 1, subtitle: "Ready to free")
        #expect(done.showsEndDot)
        // The rules did not load: no cleanable part, no dot, and not the tidy look.
        let rules = EdgeStates.dialWithoutCleanable(usedFraction: 0.8, freeBytes: gb, subtitle: EdgeStates.rulesFailedSubtitle)
        #expect(!rules.showsEndDot && !rules.tidy)
        #expect(!DialModel(state: .finding, usedFraction: 0.8, cleanableStart: 0.7, cleanableFraction: 0.1,
                           scannedFraction: 1, bytes: 1, subtitle: "").showsEndDot)
    }

    @Test func cleanableValues() {
        let items = CleanableList.items(from: [matched("xcode", inUse: inUse), matched("npm", inUse: inUse, bytes: 2 * gb)])
        let rows = CleanableList.rows(items)
        #expect(EdgeStates.cleanableIsEmpty(rows))
        #expect(Set(EdgeStates.inUseRows(rows).map(\.rule.id)) == ["xcode", "npm"])
        // "Your Mac is tidy", the free space with a full stop, and Rescan.
        #expect(EdgeStates.tidyTitle == "Your Mac is tidy")
        #expect(EdgeStates.freeOnDiskLine(83_249_000_000) == "83.2 GB free on your disk.")
        #expect(EdgeStates.freeOnDiskLine(83_299_999_999) == "83.2 GB free on your disk.")
        #expect(EdgeStates.rescan == "Rescan")
        #expect(EdgeStates.inUseHeader == "In use right now")
        // No rows at all is empty too; a free review row is not.
        #expect(EdgeStates.cleanableIsEmpty([]))
        let review = CleanableList.rows(CleanableList.items(from: [matched("dl", safety: .review)]))
        #expect(!EdgeStates.cleanableIsEmpty(review))
        #expect(EdgeStates.inUseRows(review).isEmpty)
    }
}

@Suite struct ScanFailedTests {
    @Test func withACache() {
        let cached = now.addingTimeInterval(-3_600)
        #expect(EdgeStates.scanFailure(failed: true, technical: "/System/Volumes/Data does not exist.",
                                       cachedScanDate: cached) == .showingCache(cached))
        #expect(EdgeStates.notice(for: .overview, scanFailedShowing: cached, fullDiskAccess: .granted, freeBytes: nil,
                                  totalBytes: nil) == .scanFailed(lastScan: cached))
        #expect(EdgeStates.scanFailedStatus == "Scan failed")
    }

    @Test func withoutACache() {
        #expect(EdgeStates.scanFailure(failed: true, technical: "/System/Volumes/Data does not exist.", cachedScanDate: nil)
                == .noCache(reason: "Your disk could not be found."))
        #expect(EdgeStates.scanFailure(failed: true, technical: "Could not read the volume capacity for /.", cachedScanDate: nil)
                == .noCache(reason: "Ununu was not allowed to read your disk."))
        #expect(EdgeStates.scanFailure(failed: true, technical: nil, cachedScanDate: nil)
                == .noCache(reason: "Something stopped it before it was done."))
        #expect(EdgeStates.scanFailedTitle == "The scan could not finish.")
    }

    @Test func noFailureNoState() {
        #expect(EdgeStates.scanFailure(failed: false, technical: "x", cachedScanDate: nil) == nil)
    }

    @Test func technicalTextNeverReachesTheUI() {
        guard case .noCache(let reason)? = EdgeStates.scanFailure(failed: true, technical: "ScanError.rootNotFound(\"/x\") errno 2",
                                                                    cachedScanDate: nil) else {
            Issue.record("expected a message state")
            return
        }
        #expect(!reason.contains("errno"))
        #expect(!reason.contains("/x"))
    }
}

@Suite struct RulesFallbackTests {
    private static let bundled: Data = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("rules/rules.json")
        return (try? Data(contentsOf: url)) ?? Data()
    }()

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-rules-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func noUpdateUsesTheBundledRules() throws {
        let cache = try folder()
        defer { try? FileManager.default.removeItem(at: cache) }
        let library = try RulesInfo.loadLibrary(bundledData: Self.bundled, cacheDirectory: cache, appVersion: "99.0.0")
        #expect(!library.rules.isEmpty)
        #expect(!RulesInfo.hasSetAsideUpdate(in: cache))
        #expect(EdgeStates.rulesNote(usingBuiltIn: true, updateSetAside: false) == nil)
    }

    @Test func invalidUpdateFallsBackSilentlyAndIsNotedInSettings() throws {
        let cache = try folder()
        defer { try? FileManager.default.removeItem(at: cache) }
        try Data("{ not rules".utf8).write(to: cache.appendingPathComponent(RulesUpdater.cacheFileName))
        try Data("bad signature".utf8).write(to: cache.appendingPathComponent(RulesUpdater.cacheSignatureFileName))
        // A trusted key is set, so the cache is checked, fails, and is set aside.
        let library = try RulesInfo.loadLibrary(bundledData: Self.bundled, cacheDirectory: cache, appVersion: "99.0.0",
                                                trustedKeys: ["MCowBQYDK2VwAyEAGb9ECWmEzf6FQbrBZ9w7lshQhqowtrbLDFw4rXAxZuE="])
        let bundled = try RuleLoader.load(data: Self.bundled, appVersion: "99.0.0").library
        #expect(library.version == bundled.version)
        #expect(library.rules.count == bundled.rules.count)
        #expect(RulesInfo.hasSetAsideUpdate(in: cache))
        #expect(EdgeStates.rulesNote(usingBuiltIn: true, updateSetAside: true) == "Using the built-in rules")
        // A newer valid update in use is not the fallback.
        #expect(EdgeStates.rulesNote(usingBuiltIn: false, updateSetAside: true) == nil)
    }

    @Test func brokenBundledRulesFail() throws {
        let cache = try folder()
        defer { try? FileManager.default.removeItem(at: cache) }
        #expect(throws: (any Error).self) {
            try RulesInfo.loadLibrary(bundledData: Data("{}".utf8), cacheDirectory: cache, appVersion: "99.0.0")
        }
        #expect(throws: (any Error).self) {
            try RulesInfo.loadLibrary(bundledData: nil, cacheDirectory: cache, appVersion: "99.0.0")
        }
        #expect(EdgeStates.rulesFailedStatus == "Rules could not load")
        #expect(EdgeStates.rulesFailedTitle == "Ununu could not load its rules, so it cannot suggest anything to clean.")
        #expect(EdgeStates.rulesFailedLine == "Your disk sizes are still correct.")
    }
}

@Suite struct MissingToolTests {
    private let npmThenTrash = RuleAction(preferred: .command(CommandStep(run: ["npm", "cache", "clean", "--force"])),
                                          fallback: .trash)

    @Test func toolMissingMovesToTheTrash() {
        let rule = matched("npm-cache", action: npmThenTrash).rule
        #expect(CleanableList.removalSentence(for: rule) { _ in false } == "npm is not installed, so it is moved to the Trash instead.")
        #expect(CleanableList.removalSentence(for: rule) { _ in true } == "Cleaned by npm itself, the way npm recommends.")
    }

    @Test func toolMissingDeletesRebuildableItemsDirectly() {
        let action = RuleAction(preferred: .command(CommandStep(run: ["/opt/homebrew/bin/pnpm", "store", "prune"])),
                                fallback: .delete)
        let rule = matched("pnpm-store", safety: .rebuildable, action: action).rule
        #expect(CleanableList.removalSentence(for: rule) { _ in false } == "pnpm is not installed, so it is deleted directly instead.")
    }

    @Test func noCommandNoToolNamed() {
        let rule = matched("dd").rule
        #expect(CleanableList.missingTool(for: rule) { _ in false } == nil)
        #expect(CleanableList.removalSentence(for: rule) { _ in false } == "Moved to the Trash, so you can put it back.")
    }
}

@Suite @MainActor struct HistoryUnreadableNoticeTests {
    @Test func renamedFileShowsANoticeUntilTheNextClean() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = UserDefaults(suiteName: "ununu-test-\(UUID().uuidString)")!
        let store = HistoryStore(directory: folder)
        try Data("{ not history".utf8).write(to: store.fileURL)

        let controller = HistoryController(store: store, defaults: defaults)
        await controller.load()
        #expect(controller.entries.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(!names.contains(HistoryStore.fileName))
        let kept = names.filter { $0.hasPrefix("history-unreadable-") && $0.hasSuffix(".json") }
        #expect(kept.count == 1)
        #expect(kept.first?.count == "history-unreadable-2026-12-05-0907.json".count)
        #expect(try String(contentsOf: folder.appendingPathComponent(kept[0]), encoding: .utf8) == "{ not history")
        guard case .historyUnreadable(let file)? = controller.notice else {
            Issue.record("expected the notice")
            return
        }
        #expect((file as NSString).lastPathComponent == kept[0])

        // Still there on the next launch, until a clean finishes.
        let reopened = HistoryController(store: store, defaults: defaults)
        await reopened.load()
        #expect(reopened.notice != nil)
        reopened.clearUnreadableNotice()
        #expect(reopened.notice == nil)
        #expect(HistoryController(store: store, defaults: defaults).notice == nil)
    }
}
