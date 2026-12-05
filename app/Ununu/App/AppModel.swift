// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import Foundation
import Observation
import UnunuActions
import UnunuRules
import UnunuSafety
import UnunuScan

/// The five sections in the sidebar, in order. Cmd+1 to Cmd+5 select them.
enum AppSection: Int, CaseIterable, Identifiable, Sendable {
    case overview, cleanable, spaceMap, largeFiles, history

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .cleanable: "Cleanable"
        case .spaceMap: "Space map"
        case .largeFiles: "Large files"
        case .history: "History"
        }
    }

    var icon: IconName {
        switch self {
        case .overview: .layoutGrid
        case .cleanable: .trash
        case .spaceMap: .chartTreemap
        case .largeFiles: .fileDescription
        case .history: .history
        }
    }

    /// "1" to "5".
    var shortcutDigit: Character { Character(String(rawValue + 1)) }
}

enum OnboardingStep: String, Sendable {
    case welcome, fullDiskAccess
}

/// App state shared by the window and the menu commands. Views read it and call its methods; they never read the
/// disk themselves. Navigation, onboarding and the live readings are here; Cleanable and Review are in
/// AppModel+Cleanable.swift, the clean run in AppModel+Cleaning.swift, and the Space map in MapController.
@MainActor
@Observable
final class AppModel {
    nonisolated static let dataVolume = FreeSpaceMonitor.dataVolume

    /// UserDefaults keys.
    enum Key {
        static let onboardingCompleted = "onboardingCompleted"
        static let scanWithoutFullDiskAccess = "scanWithoutFullDiskAccess"
        static let onboardingStep = "onboardingStep"
        /// Launch argument `-resetOnboarding YES` (argument domain) clears the three keys above.
        static let resetOnboarding = "resetOnboarding"
    }

    var section: AppSection = .overview
    /// The only source of displayed free space (Finder's figure, read live while Ununu is active).
    let freeSpaceMonitor: FreeSpaceMonitor
    var freeSpace: FreeSpace? { freeSpaceMonitor.freeSpace }
    /// The category Cleanable scrolls to when it opens; Cleanable clears it once used.
    var selectedCategory: RuleCategory?

    // MARK: Cleanable state (kept across sections; Review reads the selection)

    enum CleanableOrder: Sendable { case byCategory, bySize }
    var cleanableOrder: CleanableOrder = .byCategory
    /// The selection and what "Clean only this" replaced.
    var selectionState = CleanableSelection()
    /// Ids of the selected CleanableItems (matches). Reset to the defaults after every scan.
    var cleanableSelection: Set<String> {
        get { selectionState.ids }
        set { selectionState.ids = newValue }
    }
    /// The row (rule id) whose detail is shown.
    var focusedRowID: String?
    /// Items the user chose to clean anyway although they changed within the age limit. Never saved; every new scan
    /// starts with all of them kept again.
    var cleanAnyway: Set<String> = []
    /// Review, shown in place of Cleanable while set. Rebuilt from the selection each time it opens.
    var review: ReviewModel?
    /// "Empty these from the Trash afterwards", off by default.
    var emptyTrashAfterwards = false
    /// Disk scan and rule matches, read-only.
    let scan: ScanController
    /// Large files: the only place Ununu looks at personal files, and only while that screen is open.
    let largeFiles: LargeFilesController
    let history: HistoryController
    /// What to refresh on the next visit to each screen (StaleTracker, no I/O).
    var stale = StaleTracker()
    /// Overview, Cleanable and Space map scan again on their next visit.
    var scanStale: Bool { stale.scanStale }
    /// The stale mark came from Settings (Scanning, or a rule update): Overview says "Settings changed".
    var settingsChanged: Bool { stale.settingsChanged }
    /// Every setting; the only place the app reads them from.
    let settings: SettingsStore
    /// The Rules tab of Settings.
    let rulesInfo: RulesInfo

    /// False until the user finished Welcome and Full Disk Access (granted, or "Scan without it").
    private(set) var onboardingCompleted: Bool {
        didSet { defaults.set(onboardingCompleted, forKey: Key.onboardingCompleted) }
    }
    /// The user chose "Scan without it": scans are marked partial.
    private(set) var scanWithoutFullDiskAccess: Bool {
        didSet { defaults.set(scanWithoutFullDiskAccess, forKey: Key.scanWithoutFullDiskAccess) }
    }
    /// The onboarding screen shown, kept across a reopen.
    var onboardingStep: OnboardingStep {
        didSet { defaults.set(onboardingStep.rawValue, forKey: Key.onboardingStep) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var started = false
    @ObservationIgnored private var accessTask: Task<Void, Never>?
    /// Full Disk Access as last polled, live (FullDiskAccess.updates). Nil until the first reading.
    private(set) var fullDiskAccess: FullDiskAccessStatus?
    @ObservationIgnored private var activeObservers: [NSObjectProtocol] = []
    /// Whether the readings are on: Ununu is the active app and one of its windows can be seen.
    @ObservationIgnored private var readingsOn = false

    /// The Space map.
    let spaceMap: MapController
    /// The row Cleanable focuses after scrolling to a category ("See cleanable items").
    var focusAfterScroll: String?

    // MARK: Cleaning state

    /// The running clean, shown in place of Review. Nil before and after.
    var cleaning: CleaningModel?
    /// The finished clean, shown in place of Cleanable until Done or Show history.
    var done: DoneModel?
    /// While true the sidebar, Cmd+1 to Cmd+5 and Rescan do nothing, and quitting or closing asks first.
    var isCleaning: Bool { cleaning != nil }
    /// The user chose "Stop after this step" in the quit or close alert: quit once the run ends.
    var quitWhenCleanEnds = false
    @ObservationIgnored var cleanCancellation: CleanCancellation?
    /// The task that drives the running clean; kept so it can be cancelled with the model.
    @ObservationIgnored var cleanTask: Task<Void, Never>?
    /// Makes the session each clean runs through. The real one uses SafetyGuard, CommandRunner and
    /// LiveFileOperations, with history in ~/Library/Application Support/Ununu; tests pass one on fixtures.
    @ObservationIgnored let makeSession: @MainActor () -> CleanSession
    /// The Cleanable items, rows, kept group and Overview totals of the current matches, rebuilt only when the matches,
    /// the age setting or the "Clean anyway" choices change.
    @ObservationIgnored var cleanableCache: (key: CleanableKey, items: [CleanableItem], rows: [RuleRow], kept: KeptGroup,
                                              summary: OverviewSummary)?
    /// The Large files list last shown and the inputs it was worked out from.
    @ObservationIgnored private var largeFilesCache: (key: LargeFilesKey, files: [LargeFile])?

    /// The real clean: SafetyGuard, CommandRunner and LiveFileOperations through CleanSession.
    fileprivate static func liveSession() -> CleanSession {
        CleanSession(executor: CleanExecutor(guard: SafetyGuard(), runner: CommandRunner(resolver: ToolResolver())),
                     history: .standard, volume: AppModel.dataVolume)
    }

    /// Every dependency that reads the system can be passed in, so tests run without the real disk or home folder.
    init(defaults: UserDefaults = .standard,
         readCapacity: @escaping @Sendable () throws -> VolumeCapacity = { try Volumes.capacity(for: AppModel.dataVolume) },
         scan: ScanController? = nil, largeFiles: LargeFilesController? = nil, history: HistoryController? = nil,
         settings: SettingsStore? = nil, rulesInfo: RulesInfo? = nil,
         makeSession: @escaping @MainActor () -> CleanSession = AppModel.liveSession) {
        if defaults.bool(forKey: Key.resetOnboarding) {
            for key in [Key.onboardingCompleted, Key.scanWithoutFullDiskAccess, Key.onboardingStep] {
                defaults.removeObject(forKey: key)
            }
        }
        self.defaults = defaults
        let monitor = FreeSpaceMonitor(read: readCapacity)
        let scan = scan ?? ScanController(defaults: defaults)
        freeSpaceMonitor = monitor
        self.scan = scan
        self.largeFiles = largeFiles ?? LargeFilesController()
        self.history = history ?? HistoryController()
        self.settings = settings ?? SettingsStore(defaults: defaults)
        self.rulesInfo = rulesInfo ?? RulesInfo()
        spaceMap = MapController(scan: scan, freeBytes: { monitor.freeBytes })
        self.makeSession = makeSession
        onboardingCompleted = defaults.bool(forKey: Key.onboardingCompleted)
        scanWithoutFullDiskAccess = defaults.bool(forKey: Key.scanWithoutFullDiskAccess)
        onboardingStep = defaults.string(forKey: Key.onboardingStep).flatMap(OnboardingStep.init(rawValue:)) ?? .welcome
        scan.onMatched = { [weak self] matches in self?.resetCleanable(matches) }
        // The Space map's cleanable figures are Cleanable's.
        spaceMap.cleanable = { [weak self] in
            guard let self else { return (CleanableKey(matches: 0, staleDays: 0, cleanAnyway: []), []) }
            return (cleanableKey, cleanableItems.map(\.matched))
        }
        self.largeFiles.onMoved = { [weak self] in self?.largeFileTrashed() }
        self.history.onPutBack = { [weak self] in self?.markStaleAfterPutBack() }
        // The dial, the legend and the notice follow the live figure; the rest of the scan stays as scanned.
        scan.liveCapacity = { [weak self] in self?.freeSpaceMonitor.capacity }
        scan.onFinished = { [weak self] in
            Task { await self?.freeSpaceMonitor.refresh(after: .scan) }
            Task { await self?.spaceMap.resolveRuntimeNames() }
        }
        freeSpaceMonitor.onChange = { [weak self] capacity in self?.freeSpaceChanged(capacity) }
        scan.scanSettings = { [weak self] in
            self?.settings.scanSettings
                ?? ScanSettings(projectRoots: [], staleDays: SettingsStore.defaultStaleDays, excludedPaths: [])
        }
        self.settings.onScanSettingsChanged = { [weak self] in self?.stale.settingsDidChange() }
        scan.onStarted = { [weak self] in self?.stale.scanStarted() }
        self.settings.onAppearanceChanged = { AppModel.applyAppearance($0) }
        self.rulesInfo.onUpdated = { [weak self] in self?.stale.rulesUpdated() }
    }

    // MARK: Onboarding

    /// Ends onboarding and shows the shell on Overview.
    func finishOnboarding(scanWithoutFullDiskAccess withoutAccess: Bool = false) {
        if withoutAccess { scanWithoutFullDiskAccess = true }
        section = .overview
        defaults.removeObject(forKey: Key.onboardingStep)
        onboardingCompleted = true
    }

    /// Continue on Welcome: finishes at once when Full Disk Access is already granted, else shows that step.
    func continueFromWelcome() async {
        if await Self.fullDiskAccessStatus() == .granted {
            finishOnboarding()
        } else {
            onboardingStep = .fullDiskAccess
        }
    }

    /// Probes off the main thread.
    nonisolated static func fullDiskAccessStatus() async -> FullDiskAccessStatus {
        await Task.detached(priority: .userInitiated) { FullDiskAccess.status() }.value
    }

    /// Starts the live readings: free space (FreeSpaceMonitor) and Full Disk Access, both only while Ununu is the
    /// active app and one of its windows can be seen, each read once as soon as that becomes true. Safe to call more
    /// than once.
    func start() {
        guard !started else { return }
        started = true
        // The app folder list for icon patterns is read in the background before any screen needs it.
        Task { await AppIcons.shared.warm() }
        let center = NotificationCenter.default
        activeObservers = [
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.appActiveChanged(true) }
            },
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.appActiveChanged(false) }
            },
            center.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.appActiveChanged(NSApp.isActive) }
            },
        ]
        if NSApp.isActive {
            appActiveChanged(true)
        } else {
            // Launched in the background: one reading so the sidebar has a figure.
            Task { await freeSpaceMonitor.refresh(after: .launch) }
        }
    }

    /// Ununu became the active app, stopped being it, or its windows were hidden or shown. Free space and Full Disk
    /// Access poll only while it is active and a window of it can be seen.
    fileprivate func appActiveChanged(_ active: Bool) {
        let on = active && NSApp.occlusionState.contains(.visible)
        guard on != readingsOn else { return }
        readingsOn = on
        freeSpaceMonitor.setActive(on)
        accessTask?.cancel()
        accessTask = nil
        guard on else { return }
        // Once a second; the stream reads once as soon as it starts.
        accessTask = Task { [weak self] in
            for await status in FullDiskAccess.updates() {
                self?.accessChanged(to: status)
            }
        }
    }

    /// A new free figure: Review's "Free after" and Done's "Free now" follow it.
    private func freeSpaceChanged(_ capacity: VolumeCapacity) {
        let free = FreeSpace(capacity)
        if var current = review {
            current.freeNow = free.freeBytes
            current.totalBytes = free.totalBytes
            review = current
        }
        if var finished = done {
            finished.freeNow = free.freeBytes
            done = finished
        }
    }

    /// A Large files Move to Trash: free space is read again, and the stale marks follow StaleTracker.
    private func largeFileTrashed() {
        Task { await freeSpaceMonitor.refresh(after: .largeFileTrashed) }
        stale.largeFileTrashed()
    }

    /// Full Disk Access changed while the app runs. Granted: the notice fades out and a rescan starts (or runs on the
    /// next visit when a scan or clean is busy). Revoked: the notice shows and the results stay as they are.
    func accessChanged(to status: FullDiskAccessStatus) {
        let previous = fullDiskAccess
        fullDiskAccess = status
        guard status == .granted, let previous, previous != .granted else { return }
        stale.accessGranted()
        guard onboardingCompleted else { return }
        // A scan that starts clears the mark (scan.onStarted); when busy it runs on the next visit.
        if !(isCleaning || done != nil) { scan.rescan() }
    }

    // MARK: Notices

    /// The one notice for a screen: scan failed, then no Full Disk Access, then almost full (Overview only).
    func notice(for screen: EdgeStates.Screen) -> Notice? {
        var lastScan: Date?
        if case .showingCache(let date)? = scan.failure { lastScan = date }
        return EdgeStates.notice(for: screen, scanFailedShowing: lastScan, fullDiskAccess: fullDiskAccess,
                                 freeBytes: freeSpace?.freeBytes, totalBytes: freeSpace?.totalBytes)
    }

    /// A notice's TextButton.
    func perform(_ notice: Notice) {
        switch notice {
        case .scanFailed: scan.rescan()
        // The same pane as onboarding. Changes no setting.
        case .noFullDiskAccess: NSWorkspace.shared.open(Links.fullDiskAccessSettings)
        case .almostFull: showCleanable()
        case .historyUnreadable(let file): NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)])
        }
    }

    /// Does nothing while cleaning; leaving Done scans again.
    func select(_ section: AppSection) {
        guard !isCleaning else { return }
        if done != nil {
            closeDone(to: section)
            return
        }
        if section == .history && self.section != .history { history.open() }
        // Space map again while on it: back to the top, as a Finder sidebar click goes to that folder.
        if section == .spaceMap && self.section == .spaceMap { spaceMap.goToTop() }
        self.section = section
        rescanIfStale()
    }

    /// After a Put back the disk changed: the scan and Large files refresh on their next visit.
    fileprivate func markStaleAfterPutBack() {
        stale.putBack()
        Task { await freeSpaceMonitor.refresh(after: .putBack) }
        rescanIfStale()
    }

    /// Refreshes what StaleTracker says the showing screen needs: Overview, Cleanable and the Space map scan again,
    /// Large files searches again on open. Called on every section change and when the Settings window closes.
    func rescanIfStale() {
        guard onboardingCompleted, !isCleaning else { return }
        let screen = Self.staleScreen(section)
        // A scan already running: the mark stays until one starts.
        if stale.refresh(on: screen) == .rescan && scan.isRunning { return }
        switch stale.visit(screen) {
        case .rescan: scan.rescan()
        case .searchAgain: largeFiles.markStale()
        case nil: break
        }
    }

    fileprivate static func staleScreen(_ section: AppSection) -> StaleTracker.Screen {
        switch section {
        case .overview: .overview
        case .cleanable: .cleanable
        case .spaceMap: .spaceMap
        case .largeFiles: .largeFiles
        case .history: .history
        }
    }

    /// What Large files never lists: the current rule matches (they belong to Cleanable) and the Never touch folders.
    var largeFilesExcludedPaths: Set<String> {
        Set(scan.matches.map(\.result.path)).union(settings.excludedFolders)
    }

    /// The Large files rows for the view and size chosen now. Filtered and sorted again only when the search result,
    /// the rule matches, the Never touch folders, the view or the size change; the Not opened in a year view also
    /// once a minute, as its cut-off moves with the clock.
    func shownLargeFiles(now: Date) -> [LargeFile] {
        let view = largeFiles.view
        let key = LargeFilesKey(files: largeFiles.filesVersion, matches: scan.matchesVersion,
                                excluded: settings.excludedFolders, view: view, size: settings.largeFilesSize,
                                minute: view == .notOpenedInAYear ? Int(now.timeIntervalSince1970 / 60) : 0)
        if let cached = largeFilesCache, cached.key == key { return cached.files }
        let files = LargeFilesModel.files(largeFiles.files, view: view, size: key.size,
                                          matchPaths: largeFilesExcludedPaths, now: now)
        largeFilesCache = (key, files)
        return files
    }

    /// Automatic follows the system; Light and Dark apply to every window at once.
    static func applyAppearance(_ appearance: AppearanceSetting) {
        switch appearance {
        case .automatic: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Opens Cleanable; with a category, in By category scrolled to that group.
    func showCleanable(category: RuleCategory? = nil) {
        selectedCategory = category
        if category != nil { cleanableOrder = .byCategory }
        section = .cleanable
    }
}

/// What the Large files list is worked out from.
private struct LargeFilesKey: Equatable {
    let files: Int
    let matches: Int
    let excluded: [String]
    let view: LargeFilesView
    let size: LargeFilesSize
    let minute: Int
}

/// What the Cleanable list is worked out from: the matches, the age setting and the "Clean anyway" choices.
struct CleanableKey: Equatable {
    let matches: Int
    let staleDays: Int
    let cleanAnyway: Set<String>
}
