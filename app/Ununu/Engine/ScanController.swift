// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Observation
import os
import UnunuRules
import UnunuSafety
import UnunuScan

/// The read-only data pipeline behind Overview, Cleanable and the Space map: the disk scan (cached first), then the
/// rule matches with their in-use state. Heavy work runs off the main actor. Engine progress lands in a plain buffer on
/// the main actor as it arrives; a ticker copies it into the observed state at most 10 times a second, so the UI
/// redraws at a steady rate however fast the walker reports. Nothing is ever cleaned, trashed, moved or deleted here.
@MainActor
@Observable
final class ScanController {
    enum Phase: Sendable, Equatable {
        /// Before the first scan of this session.
        case idle
        /// Walking the disk.
        case scanning
        /// Matching the rules and checking what is in use.
        case finding
        /// Finished (also after a failure; `errorMessage` says what went wrong).
        case done
    }

    static let summaryKey = "lastOverviewSummary"
    /// Observed progress changes at most this often while scanning or finding.
    fileprivate static let publishInterval: Duration = .milliseconds(100)

    private(set) var phase: Phase = .idle
    private(set) var diskScan: CachedScan?
    private(set) var lastScanDate: Date?
    private(set) var fullDiskAccess: FullDiskAccessStatus = .unknown
    private(set) var partial = false
    private(set) var errorMessage: String?
    /// The disk scan threw, or the volume could not be read; no fresh scan this time. The technical error is logged,
    /// never shown.
    private(set) var scanFailed = false
    /// The technical error of the failed scan, for EdgeStates.plainReason.
    private(set) var scanFailure: String?
    /// The bundled rules could not load either: sizes only, nothing cleanable.
    private(set) var rulesFailed = false
    /// Fresh capacity of the data volume, read at the start and after matching.
    private(set) var capacity: VolumeCapacity?
    /// The last Overview numbers, from UserDefaults until this session's match finishes.
    private(set) var savedSummary: OverviewSummary?

    // Scanning
    /// Allocated bytes the walker has read so far.
    private(set) var scannedBytes: Int64 = 0
    private(set) var filesScanned = 0

    // Finding
    private(set) var rulesCompleted = 0
    private(set) var rulesTotal = 0
    /// Ready-to-free bytes found so far (free, not `never`, each path once).
    private(set) var foundBytes: Int64 = 0
    /// Categories whose every rule finished.
    private(set) var completedCategories: Set<RuleCategory> = []
    /// Ready-to-free bytes found so far per category.
    private(set) var foundByCategory: [RuleCategory: Int64] = [:]
    /// Categories the rule library has rules for.
    private(set) var libraryCategories: Set<RuleCategory> = []
    /// Each rule's category, by rule id, as last loaded (History uses it for its icons).
    private(set) var ruleCategories: [String: RuleCategory] = [:]

    // Done
    private(set) var matches: [MatchedItem] = [] {
        didSet {
            matchSummary = OverviewMetrics.summarize(matches)
            matchesVersion &+= 1
        }
    }
    /// The Overview totals of `matches`, worked out once each time they change rather than on every render.
    private(set) var matchSummary = OverviewMetrics.summarize([])
    /// Goes up by one each time `matches` changes, so screens can cache what they build from it.
    private(set) var matchesVersion = 0
    /// Running apps and processes as last read: at match time, then after each in-use recheck. The clean planner
    /// uses it.
    private(set) var snapshot = SystemSnapshot()
    /// True once a match finished in this session.
    private(set) var hasMatched = false

    var isScanningDisk: Bool { phase == .scanning }
    var isMatching: Bool { phase == .finding }
    var isRunning: Bool { phase == .scanning || phase == .finding }

    /// The Scanning settings, read when a match starts (AppModel sets it from SettingsStore). Nil: the defaults.
    @ObservationIgnored var scanSettings: (() -> ScanSettings)?
    /// Called on the main actor each time a match finishes, with its items (AppModel resets the selection).
    @ObservationIgnored var onMatched: ((_ matches: [MatchedItem]) -> Void)?
    /// The live free-space reading (FreeSpaceMonitor). The dial, the legend and Review use it over the scan's own.
    @ObservationIgnored var liveCapacity: (() -> VolumeCapacity?)?
    /// A scan or a rules retry started (StaleTracker clears its mark).
    @ObservationIgnored var onStarted: (() -> Void)?
    /// A scan or a rules retry ended (FreeSpaceMonitor reads again).
    @ObservationIgnored var onFinished: (() -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let engine: ScanEngine
    @ObservationIgnored private var started = false
    nonisolated static let log = Logger(subsystem: "app.ununu", category: "scan")
    @ObservationIgnored private var buffer = Buffer()

    /// Progress as the engine reports it, before it is published.
    private struct Buffer {
        var scannedBytes: Int64 = 0
        var filesScanned = 0
        var rulesCompleted = 0
        var rulesTotal = 0
        var foundBytes: Int64 = 0
        var foundByCategory: [RuleCategory: Int64] = [:]
        var completedCategories: Set<RuleCategory> = []
        var countedPaths: Set<String> = []
        var openRules: [RuleCategory: Set<String>] = [:]
    }

    init(defaults: UserDefaults = .standard, engine: ScanEngine = .live) {
        self.defaults = defaults
        self.engine = engine
        if let data = defaults.data(forKey: Self.summaryKey) {
            savedSummary = try? JSONDecoder().decode(OverviewSummary.self, from: data)
        }
    }

    /// Once, when the shell appears.
    func start() {
        guard !started else { return }
        started = true
        rescan()
    }

    /// True while a clean runs: no rescan starts then.
    var cleaningInProgress = false

    /// Ignored while a scan or match runs, and while cleaning. Returns whether a scan started.
    @discardableResult
    func rescan() -> Bool {
        guard !isRunning, !cleaningInProgress else { return false }
        errorMessage = nil
        scanFailed = false
        scanFailure = nil
        rulesFailed = false
        buffer = Buffer()
        publish()
        matches = []
        hasMatched = false
        libraryCategories = []
        phase = .scanning
        onStarted?()
        Task { await run() }
        Task { await tick() }
        return true
    }

    /// Cleanable's "Try again" after the rules failed: loads the rules and matches again, without a disk scan.
    func retryRules() {
        guard !isRunning, !cleaningInProgress else { return }
        errorMessage = nil
        rulesFailed = false
        buffer = Buffer()
        publish()
        matches = []
        hasMatched = false
        libraryCategories = []
        phase = .finding
        Task {
            await matchRules()
            await refreshCapacity()
            publish()
            phase = .done
            onFinished?()
        }
        Task { await tick() }
    }

    /// Scan failed: keep the cached scan with a notice, or show a message when there is none.
    var failure: EdgeStates.ScanFailure? {
        EdgeStates.scanFailure(failed: scanFailed, technical: scanFailure, cachedScanDate: diskScan?.overview.scannedAt)
    }

    /// The final numbers: from the current matches once matched, else from the saved summary.
    var metrics: OverviewMetrics? {
        guard let capacity = currentCapacity else { return nil }
        if hasMatched { return OverviewMetrics(capacity: capacity, summary: matchSummary) }
        if let savedSummary { return OverviewMetrics(capacity: capacity, summary: savedSummary) }
        return nil
    }

    /// The live reading when there is one (Finder's free figure), else the scan's own.
    var currentCapacity: VolumeCapacity? { liveCapacity?() ?? capacity ?? diskScan?.overview.capacity }

    // MARK: Publishing

    private func tick() async {
        while isRunning {
            publish()
            try? await Task.sleep(for: Self.publishInterval)
        }
        publish()
    }

    /// Copies the buffer into observed state, touching only what changed.
    private func publish() {
        if scannedBytes != buffer.scannedBytes { scannedBytes = buffer.scannedBytes }
        if filesScanned != buffer.filesScanned { filesScanned = buffer.filesScanned }
        if rulesCompleted != buffer.rulesCompleted { rulesCompleted = buffer.rulesCompleted }
        if rulesTotal != buffer.rulesTotal { rulesTotal = buffer.rulesTotal }
        if foundBytes != buffer.foundBytes { foundBytes = buffer.foundBytes }
        if foundByCategory != buffer.foundByCategory { foundByCategory = buffer.foundByCategory }
        if completedCategories != buffer.completedCategories { completedCategories = buffer.completedCategories }
    }

    // MARK: Pipeline

    private func run() async {
        await refreshCapacity()
        fullDiskAccess = await engine.fullDiskAccess()
        await scanDisk()
        publish()
        // Without any scan to show there is nothing to match against on screen: Overview, Cleanable and the Space
        // map show the message state.
        if scanFailed && diskScan == nil {
            phase = .done
            onFinished?()
            return
        }
        phase = .finding
        await matchRules()
        await refreshCapacity()
        publish()
        phase = .done
        onFinished?()
    }

    /// A cache from an older schema is not loaded (ScanCache), so it is discarded silently and replaced by this scan.
    private func scanDisk() async {
        var finished = false
        var failure: String?
        for await update in engine.scanDisk() {
            switch update {
            case .cached(let cached):
                show(cached)
            case .progress(let progress):
                buffer.scannedBytes = progress.bytesScanned
                buffer.filesScanned = progress.filesScanned
            case .finished(let fresh):
                finished = true
                show(fresh)
            case .failed(let message):
                Self.log.error("Disk scan: \(message, privacy: .public)")
                failure = message
            }
        }
        // Saving the cache can fail after a good scan; only a scan that never finished counts as failed.
        if !finished {
            scanFailed = true
            scanFailure = failure
            errorMessage = failure
        }
    }

    private func show(_ scan: CachedScan) {
        diskScan = scan
        lastScanDate = scan.overview.scannedAt
        partial = scan.overview.partial
    }

    /// What the detached matcher sends back.
    enum MatchEvent: Sendable {
        case loaded(ruleCategories: [String: RuleCategory])
        /// The bundled rules did not load (an invalid update already fell back to them).
        case rulesFailed(String)
        case step(MatchProgress, [MatchedItem])
        case snapshot(SystemSnapshot)
        case finished(Result<[MatchedItem], any Error>)
    }

    private func matchRules() async {
        let settings = scanSettings?()
        let find = engine.findMatches
        let (events, continuation) = AsyncStream<MatchEvent>.makeStream()
        let worker = Task.detached(priority: .userInitiated) {
            await find(settings, continuation)
            continuation.finish()
        }
        for await event in events {
            switch event {
            case .loaded(let ruleCategories):
                var open: [RuleCategory: Set<String>] = [:]
                for (id, category) in ruleCategories { open[category, default: []].insert(id) }
                buffer.openRules = open
                buffer.rulesTotal = ruleCategories.count
                libraryCategories = Set(open.keys)
                self.ruleCategories = ruleCategories
            case .rulesFailed(let message):
                Self.log.error("Rules: \(message, privacy: .public)")
                errorMessage = message
                failRules()
            case .snapshot(let taken):
                snapshot = taken
            case .step(let progress, let items):
                record(progress, items)
            case .finished(.success(let found)):
                finish(found)
            case .finished(.failure(let error)):
                Self.log.error("Matching: \(String(describing: error), privacy: .public)")
                errorMessage = String(describing: error)
            }
        }
        await worker.value
    }

    /// Sizes stay, nothing is cleanable. The saved summary is kept for the next launch.
    private func failRules() {
        rulesFailed = true
        matches = []
        hasMatched = true
        onMatched?([])
        buffer.foundBytes = 0
        buffer.foundByCategory = [:]
        buffer.completedCategories = []
    }

    private func record(_ progress: MatchProgress, _ items: [MatchedItem]) {
        buffer.rulesCompleted = progress.rulesCompleted
        buffer.rulesTotal = progress.rulesTotal
        for item in items where OverviewMetrics.counts(item) && buffer.countedPaths.insert(item.result.path).inserted {
            let bytes = max(0, item.result.allocatedSize)
            buffer.foundBytes += bytes
            buffer.foundByCategory[item.rule.category, default: 0] += bytes
        }
        for id in progress.finishedRuleIds {
            for category in Array(buffer.openRules.keys) where buffer.openRules[category]?.remove(id) != nil {
                if buffer.openRules[category]?.isEmpty == true { buffer.completedCategories.insert(category) }
            }
        }
    }

    private func finish(_ found: [MatchedItem]) {
        matches = found
        hasMatched = true
        onMatched?(found)
        let summary = matchSummary
        savedSummary = summary
        if let data = try? JSONEncoder().encode(summary) { defaults.set(data, forKey: Self.summaryKey) }
        // The report keeps one result per path: its totals are the final ones.
        buffer.foundBytes = summary.readyToFreeBytes
        buffer.foundByCategory = Dictionary(uniqueKeysWithValues: summary.categories.map { ($0.category, $0.bytes) })
        buffer.completedCategories = libraryCategories
        buffer.rulesCompleted = buffer.rulesTotal
    }

    /// Off the main actor: effective rule library (bundled; updates stay off while TrustedKeys is empty), a snapshot
    /// of running apps and processes, then the matches against the real home. `settings` (Settings, Scanning) gives
    /// the project folders (MatchContext.projectRoots) and the stale threshold (each project rule's
    /// inUse.staleDays), and drops every match inside a Never touch folder before it reaches the app. Each finished
    /// rule is sent with the in-use state of what it found.
    nonisolated static func findMatches(rulesURL: URL?, appVersion: String, settings: ScanSettings?,
                                                events: AsyncStream<MatchEvent>.Continuation) async {
        let effective: RuleLibrary
        do {
            effective = try RulesInfo.loadLibrary(bundledData: rulesURL.flatMap { try? Data(contentsOf: $0) },
                                                  cacheDirectory: RulesUpdater.standardCacheDirectory, appVersion: appVersion)
        } catch {
            events.yield(.rulesFailed(String(describing: error)))
            return
        }
        do {
            let library = settings?.apply(to: effective) ?? effective
            let rules = Dictionary(library.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ownStaleDays = Dictionary(effective.rules.map { ($0.id, $0.inUse.staleDays) }, uniquingKeysWith: { first, _ in first })
            events.yield(.loaded(ruleCategories: rules.mapValues(\.category)))
            let snapshot = await SystemSnapshotter.take(includeRuntimes: true)
            events.yield(.snapshot(snapshot))
            let checker = InUseChecker(snapshot: snapshot, now: Date())
            let matched: @Sendable ([RuleMatchResult]) -> [MatchedItem] = { results in
                (settings?.keep(results) ?? results).compactMap { result in
                    rules[result.ruleId].map { MatchedItem(result: result, rule: $0, inUse: checker.state(for: result, rule: $0),
                                                           ownStaleDays: ownStaleDays[result.ruleId]) }
                }
            }
            let report = try await RuleMatcher.matchAll(library, context: settings?.context() ?? MatchContext()) { progress in
                events.yield(.step(progress, matched(progress.results)))
            }
            events.yield(.finished(.success(matched(report.results))))
        } catch {
            events.yield(.finished(.failure(error)))
        }
    }

    /// Checks one item's in-use state again on a fresh snapshot (after the user quit an app). Read-only.
    @discardableResult
    func recheckInUse(path: String, ruleId: String) async -> InUseState? {
        guard let item = matches.first(where: { $0.result.path == path && $0.result.ruleId == ruleId }) else { return nil }
        let take = engine.takeSnapshot
        let (state, fresh) = await Task.detached(priority: .userInitiated) { () -> (InUseState, SystemSnapshot) in
            let snapshot = await take()
            return (InUseChecker(snapshot: snapshot, now: Date()).state(for: item.result, rule: item.rule), snapshot)
        }.value
        snapshot = fresh
        if let index = matches.firstIndex(where: { $0.result.path == path && $0.result.ruleId == ruleId }) {
            matches[index].inUse = state
        }
        return state
    }

    private func refreshCapacity() async {
        let readCapacity = engine.readCapacity
        let read = await Task.detached(priority: .utility) { readCapacity() }.value
        if let read { capacity = read }
    }
}
