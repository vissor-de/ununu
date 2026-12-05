// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuActions
import UnunuRules
import UnunuSafety

private let gb: Int64 = 1_000_000_000

private func item(_ id: String, _ method: PlannedMethod, bytes: Int64, safety: SafetyLevel = .safe,
                  path: String? = nil) -> PlanItem {
    let rule = Rule(id: id, name: id, category: .developer, explain: "e", after: "after \(id)", safety: safety, stage: 1,
                    source: "test", regenerate: "regen \(id)", match: .path(PathMatch(paths: ["~/\(id)"])),
                    action: RuleAction(preferred: .trash))
    let result = RuleMatchResult(ruleId: id, path: path ?? "/Users/test/\(id)", kind: .folder, allocatedSize: bytes,
                                 fileCount: 1, newestModification: nil, fullyReadable: true)
    return PlanItem(selected: SelectedItem(result: result, rule: rule), method: method)
}

private func plan(_ planned: [PlanItem], adminOnly: [PlanItem] = [], skipped: [PlanItem] = []) -> CleanPlan {
    let steps = planned.map { item -> PlanStep in
        if case .command(let tool, let executable, let arguments) = item.method {
            return PlanStep(stage: 1, kind: .command, ruleId: item.ruleId, items: [item],
                            command: PlannedCommand(tool: tool, executable: executable, arguments: arguments))
        }
        return PlanStep(stage: 1, kind: .files, ruleId: item.ruleId, items: [item])
    }
    return CleanPlan(steps: steps, skipped: skipped, adminOnly: adminOnly,
                     estimatedBytes: planned.reduce(0) { $0 + $1.allocatedSize }, createdAt: Date())
}

private let npm = item("npm", .command(tool: "npm", executable: "/usr/local/bin/npm", arguments: ["cache", "clean", "--force"]),
                       bytes: 8 * gb)
private let nodeModules = item("nm", .delete, bytes: 14 * gb, safety: .rebuildable)
private let derived = item("dd", .trash, bytes: 4 * gb)
private let installer = item("inst", .trash, bytes: 6 * gb, safety: .review)
private let admin = item("adm", .adminOnly(terminalCommand: "sudo mv '/Library/x' \"$HOME/.Trash/\""), bytes: 3 * gb)
private let skipped = item("skp", .skipped(reason: "Chrome is open"), bytes: 2 * gb)

@Suite struct ReviewTests {
    let review = ReviewModel(plan: plan([npm, nodeModules, derived, installer], adminOnly: [admin], skipped: [skipped]),
                             freeNow: 80 * gb, totalBytes: 500 * gb)

    @Test func freeAfterWithTheTrashSwitch() {
        var model = review
        #expect(model.cleanBytes == 26 * gb)  // tool 8 + direct 14 + trash 4; the review item is not ticked
        #expect(model.freeAfter == 102 * gb)  // trash not counted until emptied
        #expect(model.trashNote == "Up to 4.0 GB frees up when you empty the Trash")
        model.emptyTrash = true
        #expect(model.freeAfter == 106 * gb)
        #expect(model.trashNote == nil)
    }

    @Test func reviewItemsLeftOutUntilTicked() {
        var model = review
        #expect(!model.itemsToClean.contains { $0.ruleId == "inst" })
        #expect(!model.planToRun.plannedItems.contains { $0.ruleId == "inst" })
        model.tickedReview.insert(installer.id)
        #expect(model.itemsToClean.contains { $0.ruleId == "inst" })
        #expect(model.cleanBytes == 32 * gb)
        #expect(model.planToRun.estimatedBytes == 32 * gb)
        #expect(model.freeAfter == 102 * gb)  // the installer goes to the Trash
        model.emptyTrash = true
        #expect(model.freeAfter == 112 * gb)
    }

    @Test func adminOnlyAndSkippedNeverCount() {
        let only = ReviewModel(plan: plan([], adminOnly: [admin], skipped: [skipped]), freeNow: 80 * gb, totalBytes: 500 * gb)
        #expect(only.cleanBytes == 0)
        #expect(only.freeAfter == 80 * gb)
        #expect(!only.canClean)
        #expect(review.cleanBytes == 26 * gb)
        #expect(!review.planToRun.plannedItems.contains { $0.ruleId == "adm" || $0.ruleId == "skp" })
    }

    @Test func cleanDisabledWithOnlyUntickedReviewItems() {
        var model = ReviewModel(plan: plan([installer]), freeNow: 80 * gb, totalBytes: 500 * gb)
        #expect(!model.canClean)
        #expect(model.cleanBytes == 0)
        model.tickedReview.insert(installer.id)
        #expect(model.canClean)
    }

    @Test func selectAllAndDeselectAllInReviewFirst() {
        let r1 = item("inst", .trash, bytes: 1 * gb, safety: .review, path: "/Users/test/Downloads/a.dmg")
        let r2 = item("inst", .trash, bytes: 2 * gb, safety: .review, path: "/Users/test/Downloads/b.dmg")
        var model = ReviewModel(plan: plan([npm, r1, r2]), freeNow: 80 * gb, totalBytes: 500 * gb)
        model.emptyTrash = true
        #expect(model.canSelectAll(in: .reviewFirst))
        #expect(!model.canDeselectAll(in: .reviewFirst))

        // Select all: every Review first row ticked; the total, Free after and Clean follow at once.
        model.selectAll(in: .reviewFirst)
        #expect(model.tickedReview == [r1.id, r2.id])
        #expect(model.cleanBytes == 11 * gb)
        #expect(model.freeAfter == 91 * gb)
        #expect(model.planToRun.estimatedBytes == 11 * gb)
        #expect(!model.canSelectAll(in: .reviewFirst))
        #expect(model.canDeselectAll(in: .reviewFirst))

        // Deselect all: none ticked, back to the tool item alone.
        model.deselectAll(in: .reviewFirst)
        #expect(model.tickedReview.isEmpty)
        #expect(model.cleanBytes == 8 * gb)
        #expect(model.freeAfter == 88 * gb)

        // Only the group with checkboxes has them; the others change nothing.
        model.selectAll(in: .tool)
        #expect(model.tickedReview.isEmpty)
        #expect(ReviewGroupKind.allCases.filter(\.hasCheckboxes) == [.reviewFirst])
        model.tickedReview = [r1.id]
        model.deselectAll(in: .trash)
        #expect(model.tickedReview == [r1.id])
        // Mixed: both buttons work.
        #expect(model.canSelectAll(in: .reviewFirst))
        #expect(model.canDeselectAll(in: .reviewFirst))
    }

    @Test func clearsCleanWhenEverythingIsReviewAndDeselected() {
        var model = ReviewModel(plan: plan([installer]), tickedReview: [installer.id], freeNow: 80 * gb, totalBytes: 500 * gb)
        #expect(model.canClean)
        model.deselectAll(in: .reviewFirst)
        #expect(!model.canClean)
        model.selectAll(in: .reviewFirst)
        #expect(model.canClean)
    }

    @Test func selectAllVoiceOverLabels() {
        #expect(ReviewGroupKind.reviewFirst.selectAllLabel == "Select all review first items")
        #expect(ReviewGroupKind.reviewFirst.deselectAllLabel == "Deselect all review first items")
    }

    @Test func reviewOpensWithWhatWasTickedInCleanable() {
        let r1 = item("inst", .trash, bytes: 1 * gb, safety: .review, path: "/Users/test/Downloads/a.dmg")
        let r2 = item("inst", .trash, bytes: 2 * gb, safety: .review, path: "/Users/test/Downloads/b.dmg")
        let full = plan([npm, r1, r2])
        // Only the ticked review item, never the other one, never a non-review item (those have no checkbox).
        #expect(ReviewModel.ticked(plan: full, selection: [npm.id, r2.id]) == [r2.id])
        #expect(ReviewModel.ticked(plan: full, selection: [npm.id]).isEmpty)
        #expect(ReviewModel.ticked(plan: full, selection: [npm.id, r1.id, r2.id]) == [r1.id, r2.id])
        // An id not in the plan is never ticked.
        #expect(ReviewModel.ticked(plan: plan([npm]), selection: [r1.id]).isEmpty)
    }

    @Test func groupOrderAndEmptyGroupsHidden() {
        #expect(review.groups.map(\.kind) == [.reviewFirst, .tool, .direct, .trash, .adminOnly, .skipped])
        let some = ReviewModel(plan: plan([derived, npm]), freeNow: 80 * gb, totalBytes: 500 * gb)
        #expect(some.groups.map(\.kind) == [.tool, .trash])
        #expect(some.groups.map(\.kind.title) == ["Cleaned by the tool itself", "Moved to the Trash"])
    }

    @Test func rowDetails() {
        let groups = Dictionary(uniqueKeysWithValues: review.groups.map { ($0.kind, $0.rows) })
        #expect(groups[.tool]?.first?.detail == "npm cache clean --force")
        #expect(groups[.direct]?.first?.detail == "regen nm")
        #expect(groups[.trash]?.first?.detail == "after dd")
        #expect(groups[.adminOnly]?.first?.terminalCommand == "sudo mv '/Library/x' \"$HOME/.Trash/\"")
        #expect(groups[.skipped]?.first?.detail == "Chrome is open")
    }

    @Test func rowsGatherARulesItems() {
        let a = item("nm", .delete, bytes: 2 * gb, safety: .rebuildable, path: "/Users/test/a/node_modules")
        let b = item("nm", .delete, bytes: 3 * gb, safety: .rebuildable, path: "/Users/test/b/node_modules")
        let r1 = item("inst", .trash, bytes: 1 * gb, safety: .review, path: "/Users/test/Downloads/a.dmg")
        let r2 = item("inst", .trash, bytes: 1 * gb, safety: .review, path: "/Users/test/Downloads/b.dmg")
        let model = ReviewModel(plan: plan([a, b, r1, r2]), freeNow: 0, totalBytes: 100 * gb)
        let groups = Dictionary(uniqueKeysWithValues: model.groups.map { ($0.kind, $0.rows) })
        #expect(groups[.direct]?.count == 1)
        #expect(groups[.direct]?.first?.countLine == "2 folders")
        #expect(groups[.direct]?.first?.bytes == 5 * gb)
        #expect(groups[.reviewFirst]?.count == 2)  // never gathered
    }

    @Test func bars() {
        var model = review
        model.emptyTrash = true
        #expect(model.nowSegments.count == 40)
        #expect(model.nowSegments.filter { $0 == .used }.count == 34)   // 420 of 500 GB used
        #expect(model.afterSegments.filter { $0 == .used }.count == 32) // 394 GB
        #expect(model.afterSegments.filter { $0 == .cleanable }.count == 2)
    }
}
