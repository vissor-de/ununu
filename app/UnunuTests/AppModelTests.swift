// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import os
import Testing
import UnunuActions
import UnunuRules
import UnunuSafety
import UnunuScan

// AppModel and ScanController with a fake ScanEngine: no real disk scan, no real rules, no real home folder. Cleans run
// through a CleanSession on temporary folders.

private let gb: Int64 = 1_000_000_000

private func matched(_ id: String, safety: SafetyLevel = .safe, inUse: InUseState = .free,
                     bytes: Int64 = gb) -> MatchedItem {
    let rule = Rule(id: id, name: id, category: .developer, explain: "e", after: "a", safety: safety, stage: 1,
                    source: "test", match: .path(PathMatch(paths: ["~/\(id)"])), action: RuleAction(preferred: .trash))
    let result = RuleMatchResult(ruleId: id, path: "/Users/test/\(id)", kind: .folder, allocatedSize: bytes,
                                 fileCount: 1, newestModification: nil, fullyReadable: true)
    return MatchedItem(result: result, rule: rule, inUse: inUse)
}

private func capacity(free: Int64 = 80 * gb) -> VolumeCapacity {
    VolumeCapacity(path: "/d", mountPoint: "/d", volumeName: "Data", fileSystem: "apfs", totalBytes: 500 * gb,
                   availableBytes: free, availableForImportantUsageBytes: free,
                   availableForOpportunisticUsageBytes: free, readAt: Date())
}

private func cachedScan() -> CachedScan {
    let tree = ScanNode(path: "/d", name: "d", allocatedSize: 40 * gb, fileCount: 1, directoryCount: 0,
                        newestModification: nil, ownerUID: 501, fullyReadable: true, children: [])
    let overview = DiskOverview(areas: [AreaUsage(area: .systemAndMacOS, bytes: 40 * gb, largest: []),
                                        AreaUsage(area: .free, bytes: 80 * gb, largest: [])],
                                capacity: capacity(), snapshotCount: 0, scannedBytes: 40 * gb, unmeasuredBytes: 0,
                                overcountBytes: 0, partial: false, unreadableCount: 0, scannedAt: Date(), duration: 1)
    return CachedScan(schemaVersion: CachedScan.currentSchemaVersion, overview: overview, tree: tree)
}

/// What the fake engine did, counted across threads.
private final class EngineLog: Sendable {
    private let counts = OSAllocatedUnfairLock(initialState: (scans: 0, matches: 0))
    var scans: Int { counts.withLock { $0.scans } }
    var matches: Int { counts.withLock { $0.matches } }
    func scanned() { counts.withLock { $0.scans += 1 } }
    func matched() { counts.withLock { $0.matches += 1 } }
}

private enum DiskResult: Sendable { case finished, failed }
private enum RulesResult: Sendable { case found([MatchedItem]), failed }

private func engine(_ log: EngineLog, disk: DiskResult = .finished, rules: RulesResult = .found([]),
                    recheck: InUseState? = nil) -> ScanEngine {
    ScanEngine(
        scanDisk: {
            log.scanned()
            return AsyncStream { continuation in
                switch disk {
                case .finished: continuation.yield(.finished(cachedScan()))
                case .failed: continuation.yield(.failed("the disk could not be read"))
                }
                continuation.finish()
            }
        },
        findMatches: { _, events in
            log.matched()
            switch rules {
            case .found(let items):
                events.yield(.loaded(ruleCategories: Dictionary(items.map { ($0.rule.id, $0.rule.category) },
                                                                 uniquingKeysWith: { first, _ in first })))
                events.yield(.snapshot(SystemSnapshot()))
                events.yield(.finished(.success(items)))
            case .failed:
                events.yield(.rulesFailed("rules.json is not valid"))
            }
        },
        readCapacity: { capacity() },
        fullDiskAccess: { .granted },
        takeSnapshot: { SystemSnapshot() })
}

/// Waits until `condition` holds, up to a generous deadline. Only for things that must happen.
@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(10)
    while !condition() {
        guard Date() < deadline else { Issue.record("timed out"); return }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// Temporary folders for one test: a home, a history folder and a Trash.
private struct Sandbox {
    let root: URL
    let defaults: UserDefaults
    let suite: String

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-appmodel-\(UUID().uuidString)")
        for folder in ["home", "history", "Trash"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        suite = "ununu-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite) ?? .standard
    }

    var home: String { root.appendingPathComponent("home").path }
    var history: HistoryStore { HistoryStore(directory: root.appendingPathComponent("history")) }

    func remove() {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    /// A clean session that only ever acts inside the sandbox. The test items live outside its home, so the final
    /// check leaves each one alone.
    func session() -> CleanSession {
        let home = URL(fileURLWithPath: self.home)
        let executor = CleanExecutor(guard: SafetyGuard(home: home, gitPath: ""),
                                     runner: CommandRunner(resolver: ToolResolver(searchDirectories: [], home: self.home)),
                                     fileOps: FixtureTrash(trashFolder: root.appendingPathComponent("Trash").path))
        return CleanSession(executor: executor, history: history, volume: root, readCapacity: { _ in capacity() },
                            snapshotCount: { 0 }, trashFolder: root.appendingPathComponent("Trash").path)
    }

    @MainActor
    func model(_ engine: ScanEngine) -> AppModel {
        let defaults = self.defaults
        return AppModel(defaults: defaults, readCapacity: { capacity() },
                        scan: ScanController(defaults: defaults, engine: engine),
                        history: HistoryController(store: history, defaults: defaults),
                        settings: SettingsStore(defaults: defaults, home: home),
                        rulesInfo: RulesInfo(makeUpdater: { nil }, check: { _ in .failed("off") }),
                        makeSession: { self.session() })
    }
}

@MainActor
@Suite struct ScanControllerTests {
    @Test func aScanFindsTheMatchesAndReportsEachStage() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let log = EngineLog()
        let items = [matched("npm"), matched("never", safety: .never)]
        let scan = ScanController(defaults: box.defaults, engine: engine(log, rules: .found(items)))
        var events: [String] = []
        scan.onStarted = { events.append("started") }
        scan.onMatched = { events.append("matched \($0.count)") }
        scan.onFinished = { events.append("finished") }
        let version = scan.matchesVersion

        #expect(scan.rescan())
        #expect(scan.isRunning)
        try await waitUntil { scan.phase == .done }

        #expect(events == ["started", "matched 2", "finished"])
        #expect(scan.diskScan?.tree.path == "/d")
        #expect(scan.hasMatched && scan.matches == items)
        #expect(scan.matchesVersion != version)
        #expect(!scan.scanFailed && !scan.rulesFailed)
        // The never rule is not ready to free; the summary is worked out once and saved for the next launch.
        #expect(scan.metrics?.readyToFreeBytes == gb)
        #expect(scan.matchSummary.readyToFreeBytes == gb)
        #expect(box.defaults.data(forKey: ScanController.summaryKey) != nil)
        #expect(log.scans == 1 && log.matches == 1)
    }

    @Test func aFailedScanWithoutACacheDoesNotMatch() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let log = EngineLog()
        let scan = ScanController(defaults: box.defaults, engine: engine(log, disk: .failed))
        scan.rescan()
        try await waitUntil { scan.phase == .done }
        #expect(scan.scanFailed)
        #expect(scan.diskScan == nil)
        if case .noCache? = scan.failure {} else { Issue.record("expected the no-cache failure") }
        #expect(log.matches == 0)
    }

    @Test func rulesThatFailLeaveNothingCleanable() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let scan = ScanController(defaults: box.defaults, engine: engine(EngineLog(), rules: .failed))
        var matchedCounts: [Int] = []
        scan.onMatched = { matchedCounts.append($0.count) }
        scan.rescan()
        try await waitUntil { scan.phase == .done }
        #expect(scan.rulesFailed)
        #expect(scan.hasMatched && scan.matches.isEmpty)
        #expect(matchedCounts == [0])
        #expect(scan.diskScan != nil)
    }

    @Test func noScanStartsWhileOneRunsOrWhileCleaning() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let log = EngineLog()
        let scan = ScanController(defaults: box.defaults, engine: engine(log))
        scan.cleaningInProgress = true
        #expect(!scan.rescan())
        scan.cleaningInProgress = false
        #expect(scan.rescan())
        #expect(!scan.rescan())
        try await waitUntil { scan.phase == .done }
        #expect(log.scans == 1)
    }

    @Test func recheckingInUseUpdatesOnlyThatItem() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let busy = InUseState.inUse([.appRunning(name: "Xcode")])
        let scan = ScanController(defaults: box.defaults,
                               engine: engine(EngineLog(), rules: .found([matched("derived", inUse: busy), matched("npm", inUse: busy)])))
        scan.rescan()
        try await waitUntil { scan.phase == .done }
        let version = scan.matchesVersion

        // The fake snapshot has no running apps, so the item is free now.
        let state = await scan.recheckInUse(path: "/Users/test/derived", ruleId: "derived")
        #expect(state == .free)
        #expect(scan.matches.map(\.inUse) == [.free, busy])
        #expect(scan.matchesVersion != version)
        #expect(await scan.recheckInUse(path: "/Users/test/missing", ruleId: "derived") == nil)
    }
}

@MainActor
@Suite struct AppModelTests {
    private static let items = [matched("npm"), matched("pip", safety: .rebuildable), matched("downloads", safety: .review),
                                matched("never", safety: .never), matched("busy", inUse: .inUse([.appRunning(name: "Xcode")]))]

    private func scanned(_ box: Sandbox, log: EngineLog = EngineLog()) async throws -> AppModel {
        let model = box.model(engine(log, rules: .found(Self.items)))
        model.finishOnboarding()
        model.scan.rescan()
        try await waitUntil { model.scan.phase == .done }
        return model
    }

    @Test func theDefaultSelectionIsSafeAndRebuildableOnly() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box)
        let selected = Set(model.cleanableItems.filter { model.cleanableSelection.contains($0.id) }.map(\.rule.id))
        #expect(selected == ["npm", "pip"])
        // Never rules are not listed.
        #expect(!model.cleanableItems.contains { $0.rule.id == "never" })
    }

    @Test func cleanableRowsAreBuiltOncePerMatch() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box)
        let rows = model.cleanableRows
        model.toggleSelection(try #require(model.cleanableItems.first { $0.rule.id == "npm" }))
        #expect(model.cleanableRows == rows)
        #expect(model.cleanableRows == CleanableList.rows(CleanableList.items(from: model.scan.matches)))
    }

    @Test func reviewPlansOnlySelectedItemsAndNeverANeverRule() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box)
        // Select everything by id, the never rule's id included.
        model.cleanableSelection = Set(Self.items.map { CleanableItem.id(ruleId: $0.result.ruleId, path: $0.result.path) })
        model.cleanableSelection.remove(CleanableItem.id(ruleId: "pip", path: "/Users/test/pip"))
        model.startReview()
        let review = try #require(model.review)
        let planned = Set(review.plan.steps.flatMap(\.items).map(\.ruleId) + review.plan.skipped.map(\.ruleId))
        // An item in use is never planned, even when its id is in the selection.
        #expect(planned == ["npm", "downloads"])
        #expect(model.section == .cleanable)
    }

    @Test func reviewDoesNotOpenWithNothingSelected() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box)
        model.deselectAll()
        model.startReview()
        #expect(model.review == nil)
    }

    @Test func ticksCarryOverFromCleanableToReview() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box)
        let downloads = try #require(model.cleanableItems.first { $0.rule.id == "downloads" })

        // The defaults: Review first stays unticked (and is not even planned).
        model.startReview()
        #expect(model.review?.tickedReview.isEmpty == true)
        model.closeReview()

        // Ticked in the detail panel: it arrives ticked.
        model.toggleSelection(downloads)
        model.startReview()
        #expect(model.review?.tickedReview == [downloads.id])
        #expect(model.review?.itemsToClean.contains { $0.id == downloads.id } == true)

        // Review's Select all and Deselect all change only Review.
        model.deselectAllReview(in: .reviewFirst)
        #expect(model.review?.tickedReview.isEmpty == true)
        model.selectAllReview(in: .reviewFirst)
        #expect(model.review?.tickedReview == [downloads.id])
        model.closeReview()
        #expect(model.cleanableSelection.contains(downloads.id))
    }

    @Test func cleanOnlyThisCarriesOnlyTheUsersTicks() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box)
        let before = model.cleanableSelection
        let row = try #require(model.cleanableRows.first { $0.rule.id == "downloads" })
        let item = try #require(model.cleanableItems.first { $0.rule.id == "downloads" })

        // Not ticked by the user: Review opens with it planned but unticked, and Clean stays off.
        model.cleanOnly(row)
        var review = try #require(model.review)
        #expect(model.cleanableSelection == [item.id])
        #expect(review.tickedReview.isEmpty)
        #expect(!review.canClean)
        model.startClean(plan: review.plan, emptyTrash: false)
        #expect(model.cleaning == nil)

        // Back puts the selection back.
        model.closeReview()
        #expect(model.cleanableSelection == before)

        // Ticked by the user in the detail panel: it arrives ticked.
        model.toggleSelection(item)
        model.cleanOnly(row)
        review = try #require(model.review)
        #expect(review.tickedReview == [item.id])
        #expect(review.itemsToClean.map(\.id) == [item.id])
        #expect(review.canClean)
        model.closeReview()
        #expect(model.cleanableSelection == before.union([item.id]))
    }

    @Test func aPlanOfOnlyUntickedReviewItemsIsNotRun() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box)
        let downloads = CleanableItem.id(ruleId: "downloads", path: "/Users/test/downloads")
        model.cleanableSelection = [downloads]
        model.startReview()
        // Ticked in Cleanable, so ticked in Review; the user unticks it there.
        #expect(model.review?.tickedReview == [downloads])
        model.deselectAllReview(in: .reviewFirst)
        let review = try #require(model.review)
        #expect(review.tickedReview.isEmpty)
        model.startClean(plan: review.plan, emptyTrash: false)
        #expect(model.cleaning == nil)
        #expect(model.review != nil)
    }

    @Test func aFinishedCleanResetsTheSelectionAndMarksTheScanStale() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let log = EngineLog()
        let model = try await scanned(box, log: log)
        model.startReview()
        let review = try #require(model.review)
        model.startClean(plan: review.plan, emptyTrash: false)
        #expect(model.isCleaning)
        #expect(model.review == nil)
        #expect(model.scan.cleaningInProgress)

        try await waitUntil { model.done != nil }
        #expect(!model.isCleaning)
        #expect(!model.scan.cleaningInProgress)
        #expect(model.cleanableSelection.isEmpty)
        #expect(model.focusedRowID == nil)
        #expect(model.scanStale)
        // The run was written to the sandbox's history.
        #expect(box.history.load().count == 1)

        // Leaving Done scans again.
        model.closeDone(to: .history)
        #expect(model.done == nil)
        #expect(model.section == .history)
        try await waitUntil { model.scan.phase == .done }
        #expect(log.scans == 2)
    }

    @Test func nothingChangesSectionWhileCleaning() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box)
        model.startReview()
        let review = try #require(model.review)
        model.cleaning = CleaningModel(plan: review.plan, startedAt: Date())
        model.select(.history)
        #expect(model.section == .cleanable)
        model.cleaning = nil
        model.select(.history)
        #expect(model.section == .history)
    }

    @Test func onlyANewlyGrantedFullDiskAccessScansAgain() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let log = EngineLog()
        let model = try await scanned(box, log: log)
        // The first reading is not a change.
        model.accessChanged(to: .granted)
        #expect(!model.scan.isRunning)
        model.accessChanged(to: .denied)
        #expect(!model.scan.isRunning)
        model.accessChanged(to: .granted)
        #expect(model.scan.isRunning)
        try await waitUntil { model.scan.phase == .done }
        #expect(log.scans == 2)
    }

    @Test func grantedAccessBeforeOnboardingEndsOnlyMarksTheScanStale() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = box.model(engine(EngineLog()))
        model.accessChanged(to: .denied)
        model.accessChanged(to: .granted)
        #expect(!model.scan.isRunning)
        #expect(model.scanStale)
    }
}

/// A node_modules project changed `daysAgo` days back, as the scan reports it at a 14 day limit.
private func recentProject(_ name: String, daysAgo: Double) -> MatchedItem {
    let rule = Rule(id: "nm", name: "Stale node_modules", category: .developer, explain: "e", after: "a",
                    safety: .rebuildable, stage: 1, source: "test", inUse: InUse(staleDays: 14),
                    match: .dirname(DirnameMatch(names: ["node_modules"])), action: RuleAction(preferred: .delete))
    let result = RuleMatchResult(ruleId: "nm", path: "/Users/test/Desktop/\(name)/node_modules", kind: .folder,
                                 allocatedSize: gb, fileCount: 1,
                                 newestModification: Date().addingTimeInterval(-daysAgo * 86_400), fullyReadable: true)
    return MatchedItem(result: result, rule: rule,
                       inUse: daysAgo < 14 ? .inUse([.recentlyChanged(days: Int(daysAgo))]) : .free)
}

@MainActor
@Suite struct CleanAnywayTests {
    private static let items = [recentProject("five", daysAgo: 5), recentProject("forty", daysAgo: 40)]
    private static let five = CleanableItem.id(ruleId: "nm", path: "/Users/test/Desktop/five/node_modules")

    private func scanned(_ box: Sandbox, log: EngineLog) async throws -> AppModel {
        let model = box.model(engine(log, rules: .found(Self.items)))
        model.finishOnboarding()
        model.scan.rescan()
        try await waitUntil { model.scan.phase == .done }
        return model
    }

    @Test func cleanAnywayAndKeepForNow() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box, log: EngineLog())
        #expect(model.keptGroup.items.map(\.id) == [Self.five])
        model.cleanAnyway(try #require(model.keptGroup.items.first))
        #expect(model.keptGroup.items.isEmpty)
        let row = try #require(model.cleanableRows.first { $0.id == Self.five })
        #expect(row.tag == .rebuildable)
        #expect(!model.cleanableSelection.contains(Self.five), "moved in unticked")
        model.keepForNow(row)
        #expect(model.keptGroup.items.map(\.id) == [Self.five])
        #expect(!model.cleanableRows.contains { $0.id == Self.five })
    }

    @Test func theOverrideIsGoneAfterANewScan() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let log = EngineLog()
        let model = try await scanned(box, log: log)
        model.cleanAnyway(try #require(model.keptGroup.items.first))
        #expect(model.cleanAnyway == [Self.five])
        model.scan.rescan()
        try await waitUntil { model.scan.phase == .done && log.matches == 2 }
        #expect(model.cleanAnyway.isEmpty)
        #expect(model.keptGroup.items.map(\.id) == [Self.five])
    }

    @Test func changingTheSettingMovesItemsWithoutAScan() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let log = EngineLog()
        let model = try await scanned(box, log: log)
        model.settings.staleDays = 3
        #expect(model.keptGroup.items.isEmpty)
        #expect(model.cleanableRows.flatMap(\.matches).count == 2)
        model.settings.staleDays = 60
        #expect(model.keptGroup.items.count == 2)
        #expect(log.matches == 1 && log.scans == 1, "no new scan")
        #expect(!model.settingsChanged)
    }

    /// The Overview "ready to free" figure is Cleanable's header total, at once after a setting change and after
    /// "Clean anyway".
    @Test func overviewFollowsCleanable() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box, log: EngineLog())
        func cleanableTotal() -> Int64 { CleanableList.cleanableRows(model.cleanableRows).reduce(0) { $0 + $1.bytes } }
        #expect(model.overviewMetrics?.readyToFreeBytes == gb && cleanableTotal() == gb)
        model.cleanAnyway(try #require(model.keptGroup.items.first))
        #expect(model.overviewMetrics?.readyToFreeBytes == 2 * gb && cleanableTotal() == 2 * gb)
        model.keepForNow(try #require(model.cleanableRows.first { $0.id == Self.five }))
        #expect(model.overviewMetrics?.readyToFreeBytes == gb)
        model.settings.staleDays = 3
        #expect(model.overviewMetrics?.readyToFreeBytes == 2 * gb && cleanableTotal() == 2 * gb)
        model.settings.staleDays = 60
        #expect(model.overviewMetrics?.readyToFreeBytes == 0 && cleanableTotal() == 0)
        #expect(CleanableList.header(model.cleanableRows) == "Nothing to clean right now")
        #expect(model.overviewMetrics?.categories.isEmpty == true)
    }

    /// The Space map's cleanable total is Cleanable's header total and Overview's "Ready to free", at once after an
    /// age change and after "Clean anyway", without building the map again.
    @Test func spaceMapFollowsCleanable() async throws {
        let box = try Sandbox()
        defer { box.remove() }
        let model = try await scanned(box, log: EngineLog())
        model.spaceMap.refresh()
        try await waitUntil { model.spaceMap.map != nil }
        let built = model.spaceMap.mapVersion
        func agree(_ bytes: Int64) {
            let cleanable = CleanableList.cleanableRows(model.cleanableRows).reduce(0) { $0 + $1.bytes }
            #expect(cleanable == bytes)
            #expect(model.overviewMetrics?.readyToFreeBytes == bytes)
            #expect(model.spaceMap.liveMap?.cleanableTotal == bytes)
        }
        agree(gb)
        model.cleanAnyway(try #require(model.keptGroup.items.first))
        agree(2 * gb)
        model.keepForNow(try #require(model.cleanableRows.first { $0.id == Self.five }))
        agree(gb)
        model.settings.staleDays = 3
        agree(2 * gb)
        model.settings.staleDays = 60
        agree(0)
        #expect(model.spaceMap.mapVersion == built, "no new map")
    }
}
