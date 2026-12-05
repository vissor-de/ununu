// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuActions
import UnunuRules
import UnunuSafety

private let gb: Int64 = 1_000_000_000

private func matched(_ id: String, _ category: RuleCategory = .developer, bytes: Int64 = gb, safety: SafetyLevel = .safe,
                     inUse: InUseState = .free, path: String? = nil, action: RuleAction = RuleAction(preferred: .trash)) -> MatchedItem {
    let rule = Rule(id: id, name: id, category: category, explain: "e", after: "a", safety: safety, stage: 1,
                    source: "test", match: .path(PathMatch(paths: ["~/\(id)"])), action: action)
    let result = RuleMatchResult(ruleId: id, path: path ?? "/Users/test/\(id)", kind: .folder, allocatedSize: bytes,
                                 fileCount: 1, newestModification: nil, fullyReadable: true)
    return MatchedItem(result: result, rule: rule, inUse: inUse)
}

@Suite struct CleanableSelectionTests {
    @Test func defaultSelection() {
        let items = CleanableList.items(from: [
            matched("safe", safety: .safe),
            matched("rebuildable", safety: .rebuildable),
            matched("review", safety: .review),
            matched("safe-in-use", safety: .safe, inUse: .inUse([.appRunning(name: "Xcode")])),
            matched("rebuildable-in-use", safety: .rebuildable, inUse: .inUse([.processRunning(name: "node")])),
            matched("never", safety: .never),
        ])
        #expect(!items.contains { $0.rule.id == "never" })
        let selected = CleanableList.defaultSelection(items)
        let ids = Set(items.filter { selected.contains($0.id) }.map(\.rule.id))
        #expect(ids == ["safe", "rebuildable"])
        let tags = Dictionary(uniqueKeysWithValues: CleanableList.rows(items).map { ($0.rule.id, $0.tag) })
        #expect(tags["safe"] == .safe)
        #expect(tags["rebuildable"] == .rebuildable)
        #expect(tags["review"] == .reviewFirst)
        #expect(tags["safe-in-use"] == .inUse)
        #expect(tags["rebuildable-in-use"] == .inUse)
        #expect(CleanableTag.reviewFirst.rawValue == "Review first")
    }

    @Test func idsAreStableAcrossScans() {
        let first = CleanableList.items(from: [matched("npm", path: "/Users/test/.npm")])
        let second = CleanableList.items(from: [matched("npm", bytes: 3 * gb, path: "/Users/test/.npm")])
        #expect(first.map(\.id) == second.map(\.id))
    }
}

/// "nm" with three folders: two free (5 and 3 GB), one in use (4 GB).
private func nodeModulesRow() -> (RuleRow, [CleanableItem]) {
    let items = CleanableList.items(from: [
        matched("nm", bytes: 5 * gb, safety: .rebuildable, path: "/Users/test/Desktop/a/node_modules"),
        matched("nm", bytes: 3 * gb, safety: .rebuildable, path: "/Users/test/Desktop/b/node_modules"),
        matched("nm", bytes: 4 * gb, safety: .rebuildable, inUse: .inUse([.workingInProject(processName: "node", pid: 1)]),
                path: "/Users/test/Desktop/c/node_modules"),
    ])
    return (CleanableList.rows(items)[0], items)
}

@Suite struct RuleRowTests {
    @Test func oneRowPerRule() {
        let (row, items) = nodeModulesRow()
        #expect(CleanableList.rows(items).count == 1)
        #expect(row.matches.count == 3)
        #expect(row.matches.map(\.bytes) == [5 * gb, 4 * gb, 3 * gb])
    }

    @Test func checkboxStates() {
        let (row, items) = nodeModulesRow()
        let free = items.filter(\.isSelectable).map(\.id)
        #expect(row.checkState([]) == .empty)
        #expect(row.checkState([free[0]]) == .mixed)
        #expect(row.checkState(Set(free)) == .checked)
        #expect(row.checkState(CleanableList.defaultSelection(items)) == .checked)
        // Clicking: empty selects every selectable match; mixed and checked clear them all.
        #expect(row.toggled([]) == Set(free))
        #expect(row.toggled([free[0]]).isEmpty)
        #expect(row.toggled(Set(free)).isEmpty)
    }

    @Test func sizeLeavesOutInUseMatches() {
        let (row, items) = nodeModulesRow()
        #expect(row.bytes == 8 * gb)
        #expect(row.selectedBytes(Set(items.map(\.id))) == 8 * gb)
        #expect(CleanableList.groups([row]).first?.bytes == 8 * gb)
    }

    @Test func subLineCountsInUse() {
        let (row, _) = nodeModulesRow()
        #expect(row.subLine(home: "/Users/test") == "3 folders in ~/Desktop, 1 in use")
        let single = CleanableList.rows(CleanableList.items(from: [matched("npm", path: "/Users/test/.npm")]))[0]
        #expect(single.subLine(home: "/Users/test") == "~/.npm")
    }

    @Test func allInUseIsDisabled() {
        let items = CleanableList.items(from: [
            matched("chrome", inUse: .inUse([.appRunning(name: "Chrome")]), path: "/Users/test/a"),
            matched("chrome", inUse: .inUse([.appRunning(name: "Chrome")]), path: "/Users/test/b"),
        ])
        let row = CleanableList.rows(items)[0]
        #expect(row.isDisabled)
        #expect(row.tag == .inUse)
        #expect(row.bytes == 0)
        #expect(row.toggled([]).isEmpty)
        #expect(row.subLine(home: "/Users/test") == "2 folders")
        let (partly, _) = nodeModulesRow()
        #expect(!partly.isDisabled)
        #expect(partly.tag == .rebuildable)
    }

    @Test func togglingAFolderUpdatesTheRow() {
        let (row, items) = nodeModulesRow()
        var selection = CleanableList.defaultSelection(items)
        #expect(row.checkState(selection) == .checked)
        selection.remove(row.matches[0].id)  // the 5 GB folder
        #expect(row.checkState(selection) == .mixed)
        #expect(row.selectedBytes(selection) == 3 * gb)
        selection.remove(row.matches[2].id)  // the 3 GB folder
        #expect(row.checkState(selection) == .empty)
    }
}

@Suite struct CleanableSubLineTests {
    let home = "/Users/test"

    @Test func onePath() {
        #expect(CleanableList.subLine(["/Users/test/.npm/_cacache"], home: home) == "~/.npm/_cacache")
        #expect(CleanableList.subLine(["/Library/Caches/x"], home: home) == "/Library/Caches/x")
        #expect(CleanableList.tooltip(["/Users/test/.npm/_cacache"]) == "/Users/test/.npm/_cacache")
    }

    @Test func severalPathsWithACommonParent() {
        let paths = ["/Users/test/Desktop/a/node_modules", "/Users/test/Desktop/b/node_modules",
                     "/Users/test/Desktop/c/web/node_modules"]
        #expect(CleanableList.subLine(paths, home: home) == "3 folders in ~/Desktop")
        #expect(CleanableList.revealPath(paths) == "/Users/test/Desktop")
    }

    @Test func pathsWhoseOnlyCommonParentIsHome() {
        #expect(CleanableList.subLine(["/Users/test/Desktop/a", "/Users/test/Documents/b"], home: home) == "2 folders")
        #expect(CleanableList.subLine(["/Users/test/a", "/Library/b"], home: home) == "2 folders")
    }

    @Test func tooltipListsTenPaths() {
        let paths = (1...13).map { "/p/\($0)" }
        let lines = CleanableList.tooltip(paths).split(separator: "\n")
        #expect(lines.count == 11)
        #expect(lines.last == "and 3 more")
    }
}

@Suite struct CleanableRemovalTests {
    @Test func sentences() {
        #expect(CleanableList.removalSentence(.command(tool: "npm")) == "Cleaned by npm itself, the way npm recommends.")
        #expect(CleanableList.removalSentence(.command(tool: nil))
                == "Cleaned by the tool itself, the way the tool recommends.")
        #expect(CleanableList.removalSentence(.trash) == "Moved to the Trash, so you can put it back.")
        #expect(CleanableList.removalSentence(.delete)
                == "Removed directly, since millions of small files would make emptying the Trash very slow.")
    }

    @Test func methodFollowsThePlannerOrder() {
        let command = RuleAction(preferred: .command(CommandStep(run: ["npm", "cache", "clean", "--force"])), fallback: .trash)
        let rule = matched("npm-cache", action: command).rule
        #expect(CleanableList.removal(for: rule) { _ in true } == .command(tool: "npm"))
        #expect(CleanableList.removal(for: rule) { _ in false } == .trash)
        let delete = RuleAction(preferred: .delete)
        #expect(CleanableList.removal(for: matched("nm", safety: .rebuildable, action: delete).rule) { _ in true } == .delete)
        #expect(CleanableList.removal(for: matched("nm", safety: .safe, action: delete).rule) { _ in true } == .none)
    }
}

@Suite struct CleanableSortingTests {
    let rows = CleanableList.rows(CleanableList.items(from: [
        matched("a", .developer, bytes: 3 * gb),
        matched("b", .developer, bytes: 5 * gb),
        matched("c", .downloads, bytes: 7 * gb),
        matched("d", .browsers, bytes: 1 * gb),
        matched("e", .browsers, bytes: 2 * gb),
        matched("e", .browsers, bytes: 9 * gb, inUse: .inUse([.appRunning(name: "Arc")]), path: "/Users/test/e2"),
    ]))

    @Test func byCategory() {
        let groups = CleanableList.groups(rows)
        #expect(groups.map(\.category) == [.developer, .downloads, .browsers])  // 8, 7, 3 GB (in use left out)
        #expect(groups.map(\.bytes) == [8 * gb, 7 * gb, 3 * gb])
        #expect(groups[0].rows.map(\.rule.id) == ["b", "a"])
        #expect(groups[2].rows.map(\.rule.id) == ["e", "d"])
    }

    @Test func bySize() {
        #expect(CleanableList.bySize(rows).map(\.rule.id) == ["c", "b", "a", "e", "d"])
    }
}

/// Safe, rebuildable, review, an in-use safe one and a fully in-use row.
private func mixedItems() -> [CleanableItem] {
    CleanableList.items(from: [
        matched("safe", safety: .safe),
        matched("rebuildable", safety: .rebuildable, action: RuleAction(preferred: .delete)),
        matched("review", safety: .review, path: "/Users/test/Downloads/a.dmg"),
        matched("review", safety: .review, path: "/Users/test/Downloads/b.dmg"),
        matched("busy", safety: .safe, inUse: .inUse([.appRunning(name: "Xcode")])),
    ])
}

/// Review as startReview opens it: the selection planned, the user's own ticks carried over.
private func reviewFor(_ items: [CleanableItem], _ selection: Set<String>, ticks: Set<String>? = nil) -> ReviewModel {
    let matches = CleanableList.selectedForReview(items.map(\.matched), selection: selection)
    let plan = CleanPlanner.plan(matches, snapshot: SystemSnapshot(), resolver: ToolResolver(searchDirectories: []))
    return ReviewModel(plan: plan, tickedReview: ReviewModel.ticked(plan: plan, selection: ticks ?? selection),
                       freeNow: 10 * gb, totalBytes: 100 * gb)
}

@Suite struct TicksCarryOverTests {
    @Test func defaultsLeaveReviewFirstUnticked() {
        let items = mixedItems()
        let review = reviewFor(items, CleanableList.defaultSelection(items))
        #expect(review.tickedReview.isEmpty)
        #expect(!review.groups.contains { $0.kind == .reviewFirst })
    }

    @Test func aTickedReviewItemArrivesTicked() throws {
        let items = mixedItems()
        let a = try #require(items.first { $0.matched.result.path.hasSuffix("a.dmg") })
        let b = try #require(items.first { $0.matched.result.path.hasSuffix("b.dmg") })
        let review = reviewFor(items, CleanableList.defaultSelection(items).union([a.id]))
        // Only the ticked one is planned, and it arrives ticked; b was never ticked, so it is not there at all.
        #expect(review.tickedReview == [a.id])
        #expect(review.itemsToClean.contains { $0.id == a.id })
        #expect(!review.plan.plannedItems.contains { $0.id == b.id })
        #expect(review.groups.first?.kind == .reviewFirst)
        #expect(review.groups.first?.rows.map(\.id) == [a.id])
    }
}

private func ruleIds(_ items: [CleanableItem], _ selection: Set<String>) -> Set<String> {
    Set(items.filter { selection.contains($0.id) }.map(\.rule.id))
}

@Suite struct BulkSelectionTests {
    @Test func selectAllSkipsReviewAndInUse() {
        let items = mixedItems()
        #expect(ruleIds(items, CleanableList.selectAll(items, [])) == ["safe", "rebuildable"])
        // A review item the user ticked stays ticked.
        let review = items.first { $0.rule.id == "review" }!.id
        let all = CleanableList.selectAll(items, [review])
        #expect(all.contains(review))
        #expect(!all.contains { id in items.first { $0.id == id }?.rule.id == "busy" })
    }

    @Test func deselectAllClearsReviewItems() {
        let items = mixedItems()
        let review = Set(items.filter { $0.rule.id == "review" }.map(\.id))
        let selection = CleanableList.defaultSelection(items).union(review)
        #expect(CleanableList.canDeselectAll(items, selection))
        // AppModel.deselectAll() sets the selection to [].
        #expect(!CleanableList.canDeselectAll(items, []))
    }

    @Test func disabledStates() {
        let items = mixedItems()
        let defaults = CleanableList.defaultSelection(items)
        // Nothing selected: Select all works, Deselect all would change nothing.
        #expect(CleanableList.canSelectAll(items, []))
        #expect(!CleanableList.canDeselectAll(items, []))
        // Everything selectable in bulk already selected: Select all would change nothing.
        #expect(!CleanableList.canSelectAll(items, defaults))
        #expect(CleanableList.canDeselectAll(items, defaults))
        // Only a review item ticked: both work.
        let review = items.first { $0.rule.id == "review" }!.id
        #expect(CleanableList.canSelectAll(items, [review]))
        #expect(CleanableList.canDeselectAll(items, [review]))
        // Nothing selectable at all (every match in use): both disabled.
        let busy = CleanableList.items(from: [matched("busy", inUse: .inUse([.recentlyChanged(days: 0)]))])
        #expect(!CleanableList.canSelectAll(busy, []))
        #expect(!CleanableList.canDeselectAll(busy, []))
    }

    @Test func reviewNoteOnlyWithReviewRows() {
        let items = mixedItems()
        #expect(CleanableList.hasReviewRows(CleanableList.rows(items)))
        let plain = CleanableList.items(from: [matched("safe"), matched("rebuildable", safety: .rebuildable)])
        #expect(!CleanableList.hasReviewRows(CleanableList.rows(plain)))
    }
}

@Suite struct CleanOnlyThisTests {
    @Test func selectsOneRowAndBackRestores() throws {
        let items = mixedItems()
        let rows = CleanableList.rows(items)
        let reviewRow = try #require(rows.first { $0.rule.id == "review" })
        var selection = CleanableSelection(ids: CleanableList.defaultSelection(items))
        let before = selection.ids

        selection.cleanOnly(reviewRow)
        #expect(ruleIds(items, selection.ids) == ["review"])
        #expect(selection.ids.count == 2)

        // Review: nothing of the row was ticked, so Clean only this took all of it. The user ticked none of these
        // Review first items, so they arrive unticked, as in 1.0.0, and nothing is cleaned until they tick them.
        #expect(selection.explicitTicks.isEmpty)
        var review = reviewFor(items, selection.ids, ticks: selection.explicitTicks)
        #expect(review.tickedReview.isEmpty)
        #expect(review.groups.map(\.kind) == [.reviewFirst])
        #expect(review.groups[0].rows.flatMap(\.items).count == 2)
        #expect(review.itemsToClean.isEmpty)
        #expect(!review.canClean)
        review.selectAll(in: .reviewFirst)
        #expect(review.itemsToClean.count == 2)

        // Back restores the selection from before.
        selection.restore()
        #expect(selection.ids == before)
        selection.restore()
        #expect(selection.ids == before)
    }

    @Test func secondCleanOnlyKeepsTheFirstSavedSelection() throws {
        let items = mixedItems()
        let rows = CleanableList.rows(items)
        var selection = CleanableSelection(ids: CleanableList.defaultSelection(items))
        let before = selection.ids
        selection.cleanOnly(try #require(rows.first { $0.rule.id == "safe" }))
        selection.cleanOnly(try #require(rows.first { $0.rule.id == "review" }))
        selection.restore()
        #expect(selection.ids == before)
    }

    @Test func cleansOnlyTheTickedPartsOfTheRow() throws {
        let items = mixedItems()
        let rows = CleanableList.rows(items)
        let reviewRow = try #require(rows.first { $0.rule.id == "review" })
        // One file ticked in the detail panel, next to the default selection.
        let b = try #require(items.first { $0.matched.result.path.hasSuffix("b.dmg") })
        var selection = CleanableSelection(ids: CleanableList.defaultSelection(items).union([b.id]))
        let before = selection.ids

        selection.cleanOnly(reviewRow)
        #expect(selection.ids == [b.id])
        #expect(selection.explicitTicks == [b.id])
        let review = reviewFor(items, selection.ids, ticks: selection.explicitTicks)
        #expect(review.tickedReview == [b.id])
        #expect(review.itemsToClean.map(\.id) == [b.id])

        selection.restore()
        #expect(selection.ids == before)
    }

    @Test func cleanOnlyOfASafeRowKeepsItsTickedParts() throws {
        let items = CleanableList.items(from: [
            matched("nm", safety: .rebuildable, path: "/Users/test/a/node_modules"),
            matched("nm", safety: .rebuildable, path: "/Users/test/b/node_modules"),
            matched("safe"),
        ])
        let row = try #require(CleanableList.rows(items).first { $0.rule.id == "nm" })
        let a = try #require(items.first { $0.matched.result.path.hasPrefix("/Users/test/a/") })
        let safe = try #require(items.first { $0.rule.id == "safe" })
        // The user unticked b in the detail panel: only a is cleaned.
        var selection = CleanableSelection(ids: [a.id, safe.id])
        selection.cleanOnly(row)
        #expect(selection.ids == [a.id])
        #expect(CleanableList.onlyThis(row, selection: []).count == 2)
    }

    @Test func secondCleanOnlyUsesTheTicksSavedByTheFirst() throws {
        let items = mixedItems()
        let rows = CleanableList.rows(items)
        let a = try #require(items.first { $0.matched.result.path.hasSuffix("a.dmg") })
        var selection = CleanableSelection(ids: CleanableList.defaultSelection(items).union([a.id]))
        selection.cleanOnly(try #require(rows.first { $0.rule.id == "safe" }))
        selection.cleanOnly(try #require(rows.first { $0.rule.id == "review" }))
        #expect(selection.ids == [a.id])
    }

    @Test func fullyInUseRowSelectsNothing() throws {
        let rows = CleanableList.rows(mixedItems())
        let busy = try #require(rows.first { $0.rule.id == "busy" })
        #expect(busy.isDisabled)
        #expect(CleanableList.onlyThis(busy).isEmpty)
    }
}

// MARK: - Quitting apps

@Test func quitMatchesByBundleIdOnly() {
    let apps: [(bundleId: String?, name: String?, app: String)] = [
        (bundleId: "com.figma.Desktop", name: "Figma", app: "real"),
        (bundleId: "com.example.figma-clone", name: "Figma", app: "same name"),
        (bundleId: nil, name: "Figma", app: "no id"),
    ]
    #expect(RunningAppMatch.matching(apps, named: "Figma", bundleIds: ["com.figma.Desktop"]) == ["real"])
    #expect(RunningAppMatch.matching(apps, named: "Figma", bundleIds: ["com.figma.*"]) == ["real"])
    #expect(RunningAppMatch.matching([(bundleId: "com.jetbrains.rubymine", name: "RubyMine", app: "rm")], named: "x",
                                     bundleIds: ["com.jetbrains.*"]) == ["rm"])
    // Only when the rule names no bundle id does the display name count.
    #expect(RunningAppMatch.matching(apps, named: "Figma", bundleIds: []) == ["real", "same name", "no id"])
}
