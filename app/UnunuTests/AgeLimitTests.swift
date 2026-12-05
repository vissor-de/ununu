// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuActions
import UnunuRules
import UnunuSafety

// The age setting and "Clean anyway", applied to a scan's matches without scanning again: the kept group, the
// included rows, Review's line and the age limit the clean receives.

private let gb: Int64 = 1_000_000_000
private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let day: TimeInterval = 86_400

/// A node_modules project rule at the project default of 14 days, its newest change `daysAgo` days back, with the
/// in-use state the scan gave it at a 14 day limit (plus `alsoInUse`).
private func project(_ name: String, daysAgo: Double, bytes: Int64 = gb, alsoInUse: [InUseReason] = []) -> MatchedItem {
    let rule = Rule(id: "nm", name: "Stale node_modules", category: .developer, explain: "e", after: "a",
                    safety: .rebuildable, stage: 1, source: "test", inUse: InUse(staleDays: 14),
                    match: .dirname(DirnameMatch(names: ["node_modules"])), action: RuleAction(preferred: .delete))
    let changed = now.addingTimeInterval(-daysAgo * day)
    let result = RuleMatchResult(ruleId: "nm", path: "/Users/test/Desktop/\(name)/node_modules", kind: .folder,
                                 allocatedSize: bytes, fileCount: 1, newestModification: changed, fullyReadable: true)
    let reasons = alsoInUse + (daysAgo < 14 ? [InUseReason.recentlyChanged(days: Int(daysAgo))] : [])
    return MatchedItem(result: result, rule: rule, inUse: reasons.isEmpty ? .free : .inUse(reasons))
}

private func id(_ item: MatchedItem) -> String { CleanableItem.id(ruleId: item.result.ruleId, path: item.result.path) }

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
    return calendar
}()

@Suite struct AgeLimitTests {
    @Test func anItemOlderThanTheLimitIsListedNormally() {
        let items = CleanableList.items(from: [project("old", daysAgo: 20)], age: AgeLimit(days: 14, now: now))
        #expect(CleanableList.kept(items).items.isEmpty)
        let row = CleanableList.rows(items)[0]
        #expect(row.tag == .rebuildable && row.includedItemID == nil)
        #expect(CleanableList.defaultSelection(items) == [items[0].id])
    }

    @Test func anItemInsideTheLimitLandsInTheKeptGroup() {
        let items = CleanableList.items(from: [project("new", daysAgo: 3, bytes: 2 * gb), project("old", daysAgo: 20)],
                                        age: AgeLimit(days: 14, now: now))
        let kept = CleanableList.kept(items)
        #expect(kept.items.map(\.matched.result.path) == ["/Users/test/Desktop/new/node_modules"])
        #expect(kept.items[0].changedText(now: now, calendar: utc) == "Changed 3 days ago")
        #expect(KeptGroup.title == "Recently changed, kept for now")
        #expect(kept.summary == "1 item, up to 2.0 GB")
        #expect(kept.accessibilityLabel == "Recently changed, kept for now, 1 item, up to 2.0 GB")
        // Not in the rows, not ticked, not counted.
        let rows = CleanableList.rows(items)
        #expect(rows.count == 1 && rows[0].matches.count == 1 && rows[0].bytes == gb)
        #expect(!CleanableList.defaultSelection(items).contains(kept.items[0].id))
    }

    @Test func cleanAnywayMovesItUntickedIntoItsCategoryAndKeepForNowMovesItBack() {
        let recent = project("new", daysAgo: 3)
        let matches = [recent, project("old", daysAgo: 20)]
        let included = CleanableList.items(from: matches, age: AgeLimit(days: 14, cleanAnyway: [id(recent)], now: now))
        #expect(CleanableList.kept(included).items.isEmpty)
        let row = CleanableList.rows(included).first { $0.includedItemID == id(recent) }
        #expect(row != nil)
        #expect(row?.id == id(recent))
        #expect(row?.tag == .rebuildable)
        #expect(row?.category == .developer)
        #expect(row?.subLine(now: now) == "Changed 3 days ago, included by you")
        #expect(row?.checkState(CleanableList.defaultSelection(included)) == .empty)
        // Select all leaves it unticked too: the user ticks it.
        #expect(!CleanableList.selectAll(included, []).contains(id(recent)))
        // The clean skips only the age check for it.
        let item = included.first { $0.id == id(recent) }
        #expect(item?.matched.inUse == .free)
        #expect(item?.matched.rule.inUse.staleDays == 0)
        #expect(item?.includedText(now: now, calendar: utc) == "Changed 3 days ago, included by you")
        // Keep for now: the choice is gone, the item is kept again.
        let back = CleanableList.items(from: matches, age: AgeLimit(days: 14, cleanAnyway: [], now: now))
        #expect(CleanableList.kept(back).items.map(\.id) == [id(recent)])
        #expect(!CleanableList.rows(back).contains { $0.includedItemID != nil })
    }

    @Test func anItemInUseNeverGetsTheButton() {
        let busy = project("busy", daysAgo: 3, alsoInUse: [.workingInProject(processName: "node", pid: 42)])
        let items = CleanableList.items(from: [busy], age: AgeLimit(days: 14, cleanAnyway: [id(busy)], now: now))
        #expect(CleanableList.kept(items).items.isEmpty)
        #expect(!items[0].includedByYou)
        #expect(items[0].inUseReasons == [.workingInProject(processName: "node", pid: 42), .recentlyChanged(days: 3)])
        let row = CleanableList.rows(items)[0]
        #expect(row.tag == .inUse && row.includedItemID == nil)
        #expect(CleanableList.selectedForReview(items.map(\.matched), selection: [id(busy)]).isEmpty)
    }

    @Test func changingTheSettingMovesItemsBetweenTheGroups() {
        let matches = [project("five", daysAgo: 5), project("twenty", daysAgo: 20), project("forty", daysAgo: 40)]
        func kept(_ days: Int) -> [String] {
            CleanableList.kept(CleanableList.items(from: matches, age: AgeLimit(days: days, now: now))).items
                .map { $0.matched.result.path.components(separatedBy: "/")[4] }.sorted()
        }
        #expect(kept(3) == [])
        #expect(kept(7) == ["five"])
        #expect(kept(14) == ["five"])
        #expect(kept(30) == ["five", "twenty"])
        #expect(kept(60) == ["five", "forty", "twenty"])
    }

    @Test func reviewShowsTheIncludedLine() {
        let recent = project("new", daysAgo: 3)
        let items = CleanableList.items(from: [recent], age: AgeLimit(days: 14, cleanAnyway: [id(recent)], now: now))
        let selected = CleanableList.selectedForReview(items.map(\.matched), selection: [id(recent)])
        #expect(selected.count == 1 && selected[0].rule.inUse.staleDays == 0)
        let plan = CleanPlanner.plan(selected, snapshot: SystemSnapshot(), resolver: ToolResolver(searchDirectories: [], home: "/var/empty"), now: now)
        let note = items[0].includedText(now: now, calendar: utc)
        let review = ReviewModel(plan: plan, freeNow: 10 * gb, totalBytes: 100 * gb,
                                 includedNotes: [recent.result.path: note])
        let details = review.groups.flatMap(\.rows).map(\.detail)
        #expect(details == ["Changed 3 days ago, included by you"])
        // Without "Clean anyway" the planner still holds it back for its age.
        let unchanged = CleanPlanner.plan([SelectedItem(result: recent.result, rule: recent.rule)], snapshot: SystemSnapshot(),
                                          resolver: ToolResolver(searchDirectories: [], home: "/var/empty"), now: now)
        #expect(unchanged.skipped.count == 1)
    }
}
