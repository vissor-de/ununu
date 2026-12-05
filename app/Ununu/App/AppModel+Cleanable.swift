// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import UnunuActions
import UnunuRules
import UnunuSafety

/// Cleanable, Review and bulk selection: what the user picks and how it becomes a plan.
extension AppModel {
    // MARK: Cleanable

    /// The matches of the last scan (rules marked never left out), with the age setting and the "Clean anyway"
    /// choices as they are now.
    var cleanableItems: [CleanableItem] { cleanableList.items }
    /// One row per rule, and one per item included with "Clean anyway".
    var cleanableRows: [RuleRow] { cleanableList.rows }
    /// "Recently changed, kept for now".
    var keptGroup: KeptGroup { cleanableList.kept }

    /// The Overview numbers: ready to free and the categories from the same items as Cleanable, so the dial always
    /// equals Cleanable's header total and follows the age setting and "Clean anyway" at once. Before matching, the
    /// scan's own (the saved summary).
    var overviewMetrics: OverviewMetrics? {
        guard scan.hasMatched, let capacity = scan.currentCapacity else { return scan.metrics }
        return OverviewMetrics(capacity: capacity, summary: cleanableList.summary)
    }

    /// What the Cleanable list is built from: the matches, the age setting and the "Clean anyway" choices.
    var cleanableKey: CleanableKey {
        CleanableKey(matches: scan.matchesVersion, staleDays: settings.staleDays, cleanAnyway: cleanAnyway)
    }

    /// Built again only when the matches, the age setting or the "Clean anyway" choices change, not on every render
    /// or checkbox toggle. A new age setting applies at once, without a scan.
    private var cleanableList: (items: [CleanableItem], rows: [RuleRow], kept: KeptGroup, summary: OverviewSummary) {
        let key = cleanableKey
        if let cached = cleanableCache, cached.key == key { return (cached.items, cached.rows, cached.kept, cached.summary) }
        let age = AgeLimit(days: key.staleDays, cleanAnyway: key.cleanAnyway, now: Date())
        let items = CleanableList.items(from: scan.matches, age: age)
        let rows = CleanableList.rows(items)
        let kept = CleanableList.kept(items)
        let summary = OverviewMetrics.summarize(items.map(\.matched))
        cleanableCache = (key, items, rows, kept, summary)
        return (items, rows, kept, summary)
    }

    /// "Clean anyway": the item moves into its category with its normal tag, not ticked. Only for an item held back
    /// by its age alone.
    func cleanAnyway(_ item: CleanableItem) {
        guard item.isKeptForAge else { return }
        cleanableSelection.remove(item.id)
        cleanAnyway.insert(item.id)
    }

    /// "Keep for now": the included item goes back to the kept group, unticked.
    func keepForNow(_ row: RuleRow) {
        guard let id = row.includedItemID else { return }
        cleanAnyway.remove(id)
        cleanableSelection.remove(id)
        if focusedRowID == row.id { focusedRowID = nil }
    }

    func resetCleanable(_ matches: [MatchedItem]) {
        // A new scan: every recent project is kept again.
        cleanAnyway = []
        let age = AgeLimit(days: settings.staleDays, now: Date())
        selectionState.reset(CleanableList.defaultSelection(CleanableList.items(from: matches, age: age)))
        focusedRowID = nil
        // A rescan finished: the plan no longer matches the list.
        review = nil
    }

    /// The row checkbox: selects every selectable match, or clears them all when checked or mixed.
    func toggleRow(_ row: RuleRow) {
        cleanableSelection = row.toggled(cleanableSelection)
    }

    /// One folder's checkbox; in-use matches cannot be selected.
    func toggleSelection(_ item: CleanableItem) {
        if cleanableSelection.contains(item.id) {
            cleanableSelection.remove(item.id)
        } else if item.isSelectable {
            cleanableSelection.insert(item.id)
        }
    }

    /// Asks the app behind an "is open" reason to quit normally, waits up to 20 seconds for it to go, then checks
    /// the in-use state of this row's matches that it blocked. Never force-quits.
    func quitApp(named name: String, for row: RuleRow) async {
        let apps = Self.runningApps(named: name, bundleIds: row.rule.inUse.bundleIds)
        guard !apps.isEmpty else { return }
        for app in apps { app.terminate() }
        for _ in 0..<40 where apps.contains(where: { !$0.isTerminated }) {
            try? await Task.sleep(for: .milliseconds(500))
        }
        let blocked = row.matches.filter { $0.inUseReasons.contains(.appRunning(name: name)) }
        for item in blocked {
            let state = await scan.recheckInUse(path: item.matched.result.path, ruleId: item.rule.id)
            // Now free: select it when the defaults would have.
            if state == .free, CleanableList.selectedByDefault(item.rule.safety) {
                cleanableSelection.insert(item.id)
            }
        }
    }

    /// Running apps matching an in-use reason: by the rule's bundle ids only. The display name is used only when the
    /// rule lists no bundle ids, so an unrelated app with the same name is never asked to quit.
    static func runningApps(named name: String, bundleIds: [String]) -> [NSRunningApplication] {
        RunningAppMatch.matching(NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
            .map { (bundleId: $0.bundleIdentifier, name: $0.localizedName, app: $0) }, named: name, bundleIds: bundleIds)
    }

    /// Plans the selected matches with the scan's snapshot and the tool resolver, then shows Review in place of
    /// Cleanable (the sidebar keeps Cleanable). Review first items arrive ticked exactly when the user ticked them in
    /// Cleanable, in a row or in the detail panel.
    func startReview() {
        let items = cleanableItems
        let selected = CleanableList.selectedForReview(items.map(\.matched), selection: cleanableSelection)
        guard !selected.isEmpty else { return }
        let plan = CleanPlanner.plan(selected, snapshot: scan.snapshot, resolver: ToolResolver())
        let capacity = scan.currentCapacity
        let now = Date()
        let included = Dictionary(items.filter(\.includedByYou).map { ($0.matched.result.path, $0.includedText(now: now)) },
                                  uniquingKeysWith: { first, _ in first })
        review = ReviewModel(plan: plan, tickedReview: ReviewModel.ticked(plan: plan, selection: selectionState.explicitTicks),
                             freeNow: freeSpace?.freeBytes ?? capacity?.availableForImportantUsageBytes ?? 0,
                             totalBytes: freeSpace?.totalBytes ?? capacity?.totalBytes ?? 0, includedNotes: included)
        section = .cleanable
    }

    /// Back to Cleanable. The selection stays, or returns to what it was before "Clean only this".
    func closeReview() {
        review = nil
        selectionState.restore()
    }

    // MARK: Bulk selection

    /// Whether Cleanable is what the user is looking at (for Cmd+A and Shift+Cmd+A).
    var isCleanableActive: Bool {
        onboardingCompleted && section == .cleanable && review == nil && cleaning == nil && done == nil
    }

    /// Every safe or rebuildable match that is not in use; never review items.
    func selectAll() {
        cleanableSelection = CleanableList.selectAll(cleanableItems, cleanableSelection)
    }

    /// Clears the whole selection, review items included.
    func deselectAll() {
        cleanableSelection = []
    }

    /// Selects only this row's ticked matches (all its selectable ones when none is ticked) and opens Review. Review
    /// first parts the user ticked arrive ticked; with none ticked they arrive unticked. Back restores the selection.
    func cleanOnly(_ row: RuleRow) {
        guard !row.isDisabled else { return }
        selectionState.cleanOnly(row)
        startReview()
    }

    /// Select all in a Review group's header.
    func selectAllReview(in kind: ReviewGroupKind) {
        review?.selectAll(in: kind)
    }

    /// Deselect all in a Review group's header.
    func deselectAllReview(in kind: ReviewGroupKind) {
        review?.deselectAll(in: kind)
    }

    func toggleReviewItem(_ id: String) {
        guard var current = review else { return }
        if current.tickedReview.contains(id) { current.tickedReview.remove(id) } else { current.tickedReview.insert(id) }
        review = current
    }

    /// "See cleanable items": Cleanable in By category, the largest rule row under the tile focused.
    func showCleanable(under tile: MapTile) {
        guard let ruleId = spaceMap.liveMap?.largestRule(under: tile),
              let category = scan.matches.first(where: { $0.result.ruleId == ruleId })?.rule.category else { return }
        focusAfterScroll = ruleId
        showCleanable(category: category)
    }
}
