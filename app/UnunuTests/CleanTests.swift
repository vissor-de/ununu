// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuActions
import UnunuRules
import UnunuSafety
import UnunuScan

private let gb: Int64 = 1_000_000_000
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func item(_ id: String, _ method: PlannedMethod, bytes: Int64, safety: SafetyLevel = .safe,
                  regenerate: String? = nil, path: String? = nil) -> PlanItem {
    let rule = Rule(id: id, name: "Rule \(id)", category: .developer, explain: "e", after: "a", safety: safety, stage: 1,
                    source: "test", regenerate: regenerate, match: .path(PathMatch(paths: ["~/\(id)"])),
                    action: RuleAction(preferred: .trash))
    let result = RuleMatchResult(ruleId: id, path: path ?? "/Users/test/\(id)", kind: .folder, allocatedSize: bytes,
                                 fileCount: 1, newestModification: nil, fullyReadable: true)
    return PlanItem(selected: SelectedItem(result: result, rule: rule), method: method)
}

private let npmCommand = PlannedCommand(tool: "npm", executable: "/usr/local/bin/npm", arguments: ["cache", "clean", "--force"])
private let nodeModules = item("nm", .delete, bytes: 6 * gb, safety: .rebuildable, regenerate: "npm install")
private let npm = item("npm", .command(tool: "npm", executable: "/usr/local/bin/npm", arguments: ["cache", "clean", "--force"]),
                       bytes: 2 * gb)
private let derived = item("dd", .trash, bytes: 2 * gb)
private let installer = item("inst", .trash, bytes: 1 * gb, safety: .review, path: "/Users/test/Downloads/a.dmg")

private func testPlan(_ steps: [[PlanItem]]) -> CleanPlan {
    let built = steps.enumerated().map { index, items -> PlanStep in
        if case .command = items[0].method {
            return PlanStep(stage: index, kind: .command, ruleId: items[0].ruleId, items: items, command: npmCommand)
        }
        return PlanStep(stage: index, kind: .files, ruleId: items[0].ruleId, items: items)
    }
    return CleanPlan(steps: built, skipped: [], adminOnly: [], estimatedBytes: built.flatMap(\.items).reduce(0) { $0 + $1.allocatedSize },
                     createdAt: start)
}

private let plan = testPlan([[nodeModules], [npm], [derived], [installer]])

private func report(_ item: PlanItem, _ outcome: ItemOutcome) -> ItemReport {
    ItemReport(item: item, outcome: outcome, startedAt: start, finishedAt: start)
}

private func stepReport(_ index: Int, _ outcomes: [(PlanItem, ItemOutcome)], command: CommandResult? = nil) -> StepReport {
    StepReport(stepIndex: index, step: plan.steps[index], command: command, items: outcomes.map { report($0.0, $0.1) })
}

private func capacity(_ available: Int64) -> VolumeCapacity {
    VolumeCapacity(path: "/", mountPoint: "/", volumeName: "Data", fileSystem: "apfs", totalBytes: 500 * gb,
                   availableBytes: available, availableForImportantUsageBytes: available,
                   availableForOpportunisticUsageBytes: available, readAt: start)
}

/// A history entry with the given gain and explanations.
private func entry(gain: Int64, cancelled: Bool = false, explanations: [GainExplanation] = [],
                   items: [HistoryItem] = []) -> HistoryEntry {
    HistoryEntry(startedAt: start, finishedAt: start, cancelled: cancelled, capacityBefore: capacity(80 * gb),
                 capacityAfter: capacity(80 * gb + gain), measuredGainBytes: gain, estimatedBytes: 10 * gb, items: items,
                 explanations: explanations)
}

/// Runs the events of a clean in which every item succeeds, up to and including step `through`.
private func cleaning(through: Int, now: Date = start) -> CleaningModel {
    var model = CleaningModel(plan: plan, startedAt: start)
    let outcomes: [ItemOutcome] = [.deleted, .commandSucceeded, .trashed(trashPath: "/Users/test/.Trash/dd"),
                                   .trashed(trashPath: "/Users/test/.Trash/a.dmg")]
    for index in 0...through {
        let step = plan.steps[index]
        model.apply(.stepStarted(index, step), now: now)
        for planItem in step.items {
            model.apply(.itemStarted(planItem), now: now)
            model.apply(.itemFinished(report(planItem, outcomes[index])), now: now)
        }
        model.apply(.stepFinished(stepReport(index, step.items.map { ($0, outcomes[index]) })), now: now)
    }
    return model
}

@Suite struct CleanRequestTests {
    @Test func untickedReviewItemsAreLeftOut() {
        let request = CleanRequest.make(plan: plan, tickedReview: [], emptyTrash: false)
        #expect(!request.plan.plannedItems.contains { $0.ruleId == "inst" })
        #expect(request.plan.steps.count == 3)
        #expect(request.plan.estimatedBytes == 10 * gb)

        let ticked = CleanRequest.make(plan: plan, tickedReview: [installer.id], emptyTrash: false)
        #expect(ticked.plan.plannedItems.contains { $0.ruleId == "inst" })
        #expect(ticked.plan.estimatedBytes == 11 * gb)
    }

    @Test func emptyTrashIsPassedThrough() {
        #expect(CleanRequest.make(plan: plan, tickedReview: [], emptyTrash: true).emptyTrashedItems)
        #expect(!CleanRequest.make(plan: plan, tickedReview: [], emptyTrash: false).emptyTrashedItems)
    }
}

@Suite struct CleaningModelTests {
    @Test func progressFromEvents() {
        var model = CleaningModel(plan: plan, startedAt: start)
        #expect(model.totalBytes == 11 * gb)
        #expect(model.freedBytes == 0 && model.percentText == "0%")
        #expect(model.steps.map(\.status) == [.waiting, .waiting, .waiting, .waiting])
        #expect(model.stepText == "Step 1 of 4")

        model.apply(.stepStarted(0, plan.steps[0]), now: start)
        #expect(model.steps[0].status == .running)
        model.apply(.itemFinished(report(nodeModules, .deleted)), now: start)
        #expect(model.freedBytes == 6 * gb)
        #expect(model.percentText == "54%")
        #expect(model.segments.filter { $0 == .cleanable }.count == 22)

        model = cleaning(through: 1)
        #expect(model.freedBytes == 8 * gb)
        #expect(model.percentText == "72%")
        #expect(model.stepText == "Step 2 of 4")
        #expect(model.steps.map(\.status) == [.done, .done, .waiting, .waiting])

        // A failed item counts towards progress, not towards what was freed.
        model.apply(.stepStarted(2, plan.steps[2]), now: start)
        #expect(model.steps[2].liveSubLine == "Moved to the Trash")
        model.apply(.itemFinished(report(derived, .failed("Permission denied"))), now: start)
        model.apply(.stepFinished(stepReport(2, [(derived, .failed("Permission denied"))])), now: start)
        #expect(model.freedBytes == 8 * gb)
        #expect(model.percentText == "90%")
        #expect(model.steps[2].status == .failed)
        #expect(model.steps[2].liveSubLine == "Permission denied")
    }

    @Test func subLines() {
        var model = CleaningModel(plan: plan, startedAt: start)
        #expect(model.steps[0].liveSubLine == "Removed directly")
        model.apply(.stepStarted(1, plan.steps[1]), now: start)
        #expect(model.steps[1].liveSubLine == "Running npm cache clean --force")
        let result = CommandResult(tool: "npm", executable: "/usr/local/bin/npm", arguments: ["cache", "clean", "--force"],
                                   exitCode: 0, timedOut: false, duration: 1,
                                   stdoutTail: (1...30).map { "line \($0)" }.joined(separator: "\n") + "\n", stderrTail: "")
        model.apply(.stepFinished(stepReport(1, [(npm, .commandSucceeded)], command: result)), now: start)
        #expect(model.steps[1].liveSubLine == "Cleaned by npm")
        #expect(model.steps[1].outputLines.count == 20)
        #expect(model.steps[1].outputLines.first == "line 11" && model.steps[1].outputLines.last == "line 30")
    }

    @Test func noEstimateInTheFirstFiveSeconds() {
        let model = cleaning(through: 0, now: start.addingTimeInterval(4))
        #expect(model.estimatePrefix == nil)
        #expect(model.note == "Each step finishes before the next one starts.")
    }

    @Test func estimateTexts() {
        #expect(CleaningModel.estimateText(30) == "Less than a minute left. ")
        #expect(CleaningModel.estimateText(70) == "About a minute left. ")
        #expect(CleaningModel.estimateText(300) == "About 5 minutes left. ")
        var model = cleaning(through: 0, now: start.addingTimeInterval(4))
        // 6 of 11 GB in 12 s: 10 s left.
        model.updateEstimate(now: start.addingTimeInterval(12))
        #expect(model.note == "Less than a minute left. Each step finishes before the next one starts.")
    }

    @Test func estimateNeverRisesByMoreThanHalf() {
        var model = CleaningModel(plan: plan, startedAt: start)
        model.apply(.stepStarted(0, plan.steps[0]), now: start)
        model.apply(.itemFinished(report(nodeModules, .deleted)), now: start.addingTimeInterval(6))
        // 6 of 11 GB in 6 s: 5 s left.
        let first = try! #require(model.shownRemainingSeconds)
        #expect(abs(first - 5) < 0.001)
        // Nothing finishes for a long time: the rate drops, the estimate may only rise 50% per update.
        var last = first
        for second in stride(from: 7.0, through: 600, by: 1) {
            model.updateEstimate(now: start.addingTimeInterval(second))
            let shown = try! #require(model.shownRemainingSeconds)
            #expect(shown <= last * 1.5 + 0.0001)
            last = shown
        }
        // Falling estimates show at once.
        model.apply(.stepStarted(1, plan.steps[1]), now: start.addingTimeInterval(601))
        model.apply(.itemFinished(report(npm, .commandSucceeded)), now: start.addingTimeInterval(601))
        model.apply(.itemFinished(report(derived, .trashed(trashPath: "/t/dd"))), now: start.addingTimeInterval(601))
        #expect(try! #require(model.shownRemainingSeconds) < last)
    }

    @Test func stopButton() {
        var model = cleaning(through: 0)
        #expect(model.stopTitle == "Stop after this step")
        #expect(model.canStop)
        model.requestStop()
        #expect(model.stopTitle == "Stopping after this step")
        #expect(!model.canStop)
        // A step can take a while: the progress text says which one finishes first.
        #expect(model.note == "Finishing \(model.steps[0].name), then stopping")
        var finished = cleaning(through: 3)
        finished.apply(.finished(CleanRunReport(steps: [], skippedBeforeRun: [], startedAt: start, finishedAt: start,
                                                cancelled: false, removedBytesEstimate: 0)), now: start)
        #expect(!finished.canStop)
    }
}

@Suite struct DoneModelTests {
    @Test func finished() {
        let model = cleaning(through: 3)
        let gain = GainExplanation(reason: .inTrash, bytes: 3 * gb, plainText: "3.0 GB went to the Trash. It frees up when you empty the Trash.")
        let done = DoneModel(entry: entry(gain: 8 * gb, explanations: [gain]), failure: nil, cleaning: model,
                             fallbackFree: 0, fallbackTotal: 0)
        #expect(done.title == "Done")
        #expect(done.freedBytes == 8 * gb)
        #expect(done.freeBefore == 80 * gb && done.freeNow == 88 * gb)
        #expect(done.lines == [gain.plainText])
        #expect(done.steps.map(\.finalSubLine) == ["Removed directly", "Cleaned by npm", "Moved to the Trash", "Moved to the Trash"])
        #expect(done.hint == "To get it back: npm install")
        #expect(done.nowSegments.filter { $0 == .cleanable }.count > 0)
    }

    @Test func emptiedFromTheTrash() {
        let emptied = HistoryItem(ruleId: "dd", ruleName: "dd", path: derived.path, allocatedSize: 2 * gb, method: .trash,
                                  outcome: .trashed(trashPath: "/Users/test/.Trash/dd"), trashPath: "/Users/test/.Trash/dd",
                                  emptiedFromTrash: true)
        let done = DoneModel(entry: entry(gain: 10 * gb, items: [emptied]), failure: nil, cleaning: cleaning(through: 3),
                             fallbackFree: 0, fallbackTotal: 0)
        #expect(done.steps[2].finalSubLine == "Moved to the Trash and emptied")
        #expect(done.steps[3].finalSubLine == "Moved to the Trash")
    }

    @Test func cancelled() {
        var model = cleaning(through: 0)
        model.requestStop()
        for index in 1..<4 {
            model.apply(.stepStarted(index, plan.steps[index]), now: start)
            model.apply(.stepFinished(stepReport(index, plan.steps[index].items.map { ($0, .cancelled) })), now: start)
        }
        let done = DoneModel(entry: entry(gain: 6 * gb, cancelled: true), failure: nil, cleaning: model, fallbackFree: 0,
                             fallbackTotal: 0)
        #expect(done.title == "Stopped")
        #expect(done.steps.map(\.status) == [.done, .cancelled, .cancelled, .cancelled])
        #expect(done.steps.dropFirst().allSatisfy { $0.finalSubLine == "Not started" })
        #expect(done.lines.isEmpty)
    }

    @Test func failed() {
        let model = CleaningModel(plan: plan, startedAt: start)
        let message = "Free space could not be read before the clean, so nothing was cleaned: x"
        let done = DoneModel(entry: nil, failure: message, cleaning: model, fallbackFree: 70 * gb, fallbackTotal: 500 * gb)
        #expect(done.title == "Done")
        #expect(done.lines.first == message)
        #expect(done.freedBytes == 0 && done.freeBefore == 70 * gb && done.freeNow == 70 * gb)
        #expect(done.steps.allSatisfy { $0.finalSubLine == "Not started" })
        #expect(done.hint == "")

        // A step that failed shows its reason.
        var partly = cleaning(through: 0)
        partly.apply(.stepStarted(1, plan.steps[1]), now: start)
        partly.apply(.stepFinished(stepReport(1, [(npm, .failed("npm exited with code 1"))])), now: start)
        let withEntry = DoneModel(entry: entry(gain: 6 * gb), failure: "The history entry could not be saved: disk full",
                                  cleaning: partly, fallbackFree: 0, fallbackTotal: 0)
        #expect(withEntry.lines.first == "The history entry could not be saved: disk full")
        #expect(withEntry.steps[1].finalSubLine == "npm exited with code 1")
        #expect(withEntry.steps[1].status == .failed)
    }

    @Test func zeroGain() {
        let done = DoneModel(entry: entry(gain: 0), failure: nil, cleaning: cleaning(through: 1), fallbackFree: 0, fallbackTotal: 0)
        #expect(done.lines == ["Nothing was freed. See History for each item."])
        let negative = DoneModel(entry: entry(gain: -gb), failure: nil, cleaning: cleaning(through: 1), fallbackFree: 0,
                                 fallbackTotal: 0)
        #expect(negative.freedBytes == 0)
        #expect(negative.lines == [DoneModel.nothingFreed])
        let explained = DoneModel(entry: entry(gain: 0, explanations: [GainExplanation(reason: .snapshots, bytes: nil, plainText: "s")]),
                                  failure: nil, cleaning: cleaning(through: 1), fallbackFree: 0, fallbackTotal: 0)
        #expect(explained.lines == ["s"])
    }

    @Test func hints() {
        // One rule with a hint: that hint. None cleaned: empty.
        #expect(DoneModel(entry: entry(gain: gb), failure: nil, cleaning: cleaning(through: 3), fallbackFree: 0,
                          fallbackTotal: 0).hint == "To get it back: npm install")
        #expect(DoneModel(entry: nil, failure: "x", cleaning: CleaningModel(plan: plan, startedAt: start), fallbackFree: 0,
                          fallbackTotal: 0).hint == "")

        // Several: the general line.
        let cargo = item("target", .delete, bytes: gb, safety: .rebuildable, regenerate: "cargo build")
        let several = testPlan([[nodeModules], [cargo]])
        var model = CleaningModel(plan: several, startedAt: start)
        for (index, planItem) in [nodeModules, cargo].enumerated() {
            model.apply(.stepStarted(index, several.steps[index]), now: start)
            model.apply(.itemFinished(report(planItem, .deleted)), now: start)
            model.apply(.stepFinished(StepReport(stepIndex: index, step: several.steps[index], command: nil,
                                                 items: [report(planItem, .deleted)])), now: start)
        }
        let done = DoneModel(entry: entry(gain: 7 * gb), failure: nil, cleaning: model, fallbackFree: 0, fallbackTotal: 0)
        #expect(done.hint == "Some folders come back when you use them again. History shows how.")

        // A hinted rule whose items all failed gives no hint.
        var failedModel = CleaningModel(plan: several, startedAt: start)
        failedModel.apply(.stepFinished(StepReport(stepIndex: 0, step: several.steps[0], command: nil,
                                                   items: [report(nodeModules, .skipped("In use"))])), now: start)
        failedModel.apply(.stepFinished(StepReport(stepIndex: 1, step: several.steps[1], command: nil,
                                                   items: [report(cargo, .deleted)])), now: start)
        #expect(DoneModel(entry: entry(gain: gb), failure: nil, cleaning: failedModel, fallbackFree: 0,
                          fallbackTotal: 0).hint == "To get it back: cargo build")
    }
}

@Suite struct AlreadyGoneTests {
    /// An item gone between the scan and the clean is skipped by the executor with SafetyGuard's "No longer
    /// exists"; Cleaning and Done read "Already gone". Other skips keep their own reason.
    @Test func goneItemReadsAlreadyGone() {
        var model = CleaningModel(plan: plan, startedAt: start)
        let gone = ItemOutcome.skipped(DenyReason.missing.plainText)
        model.apply(.stepStarted(2, plan.steps[2]), now: start)
        model.apply(.itemFinished(report(derived, gone)), now: start)
        model.apply(.stepFinished(stepReport(2, [(derived, gone)])), now: start)
        #expect(model.steps[2].status == .failed)
        #expect(model.steps[2].finalSubLine == "Already gone")
        #expect(model.steps[2].liveSubLine == "Already gone")
        #expect(CleanStepRow.plainSkip("Tracked by git") == "Tracked by git")
    }
}
