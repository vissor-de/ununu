// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuActions
import UnunuRules
import UnunuSafety

/// What a clean is started with: the Review plan with unticked Review first items left out, and the Trash switch.
struct CleanRequest: Equatable, Sendable {
    var plan: CleanPlan
    var emptyTrashedItems: Bool

    /// The plan as ReviewModel.planToRun builds it: only ticked Review first items stay.
    static func make(plan: CleanPlan, tickedReview: Set<String>, emptyTrash: Bool) -> CleanRequest {
        let review = ReviewModel(plan: plan, tickedReview: tickedReview, emptyTrash: emptyTrash, freeNow: 0, totalBytes: 0)
        return CleanRequest(plan: review.planToRun, emptyTrashedItems: emptyTrash)
    }
}

enum StepStatus: Equatable, Sendable {
    case waiting, running, done, failed, cancelled

    /// What VoiceOver reads for the status mark.
    static func label(_ status: StepStatus) -> String {
        switch status {
        case .waiting: "Waiting"
        case .running: "Running"
        case .done: "Done"
        case .failed: "Not cleaned"
        case .cancelled: "Not started"
        }
    }
}

/// One PlanStep as Cleaning and Done show it.
struct CleanStepRow: Identifiable, Equatable, Sendable {
    let index: Int
    let step: PlanStep
    var status: StepStatus = .waiting
    /// By plan item path.
    var outcomes: [String: ItemOutcome] = [:]
    var command: CommandResult?
    /// Paths emptied from the Trash afterwards (from the history entry).
    var emptied: Set<String> = []

    var id: Int { index }
    var name: String { step.items.first?.ruleName ?? step.ruleId }
    var category: RuleCategory { step.items.first?.selected.rule.category ?? .system }
    var bytes: Int64 { step.items.reduce(0) { $0 + $1.allocatedSize } }
    var isCommand: Bool { step.kind == .command }
    var tool: String { step.command?.tool ?? "" }

    fileprivate static let outputLineLimit = 20

    /// The command's output, stdout then stderr, last 20 lines.
    var outputLines: [String] {
        guard let command else { return [] }
        let text = [command.stdoutTail, command.stderrTail].filter { !$0.isEmpty }.joined(separator: "\n")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let trimmed = lines.last == "" ? Array(lines.dropLast()) : lines
        return Array(trimmed.suffix(Self.outputLineLimit))
    }

    /// The method in words, once done.
    private var doneText: String {
        switch step.kind {
        case .command: return "Cleaned by \(tool)"
        case .files:
            switch step.items.first?.method {
            case .delete: return "Removed directly"
            default:
                let trashed = step.items.filter { if case .trashed = outcomes[$0.path] { true } else { false } }
                if !trashed.isEmpty && trashed.allSatisfy({ emptied.contains($0.path) }) { return "Moved to the Trash and emptied" }
                return "Moved to the Trash"
            }
        }
    }

    /// The first reason an item was not cleaned. An item gone between the scan and the clean reads "Already gone".
    var reason: String? {
        for item in step.items {
            switch outcomes[item.path] {
            case .failed(let text)?: return text
            case .skipped(let text)?: return Self.plainSkip(text)
            default: continue
            }
        }
        return nil
    }

    /// The executor skips an item that no longer exists with SafetyGuard's "No longer exists".
    static func plainSkip(_ reason: String) -> String {
        reason == DenyReason.missing.plainText ? EdgeStates.alreadyGone : reason
    }

    /// The sub line while cleaning.
    var liveSubLine: String {
        switch status {
        case .running where isCommand:
            return (["Running", tool] + (step.command?.arguments ?? [])).joined(separator: " ")
        case .failed: return reason ?? "Not cleaned"
        case .cancelled: return "Not started"
        default: return doneText
        }
    }

    /// The sub line on Done.
    var finalSubLine: String {
        switch status {
        case .done:
            let left = step.items.filter { !Self.succeeded(outcomes[$0.path]) }.count
            return left == 0 ? doneText : "\(doneText), \(left) left as is"
        case .failed: return reason ?? "Not cleaned"
        case .cancelled, .waiting, .running: return "Not started"
        }
    }

    static func succeeded(_ outcome: ItemOutcome?) -> Bool {
        switch outcome {
        case .trashed?, .deleted?, .commandSucceeded?: true
        default: false
        }
    }

    /// From the outcomes of every item: all cancelled, at least one cleaned, or none cleaned.
    mutating func settle() {
        let all = step.items.map { outcomes[$0.path] }
        if all.allSatisfy({ $0 == nil || $0 == .cancelled }) {
            status = .cancelled
        } else if all.contains(where: Self.succeeded) {
            status = .done
        } else {
            status = .failed
        }
    }
}

/// The Cleaning screen's state, fed with the session's events. Pure: no clock of its own, `now` comes in.
struct CleaningModel: Equatable, Sendable {
    var steps: [CleanStepRow]
    /// Plan sizes of everything that will run.
    let totalBytes: Int64
    let startedAt: Date
    /// Plan sizes of the items cleaned so far (trashed, deleted, cleaned by a tool).
    private(set) var freedBytes: Int64 = 0
    /// Plan sizes of the items finished so far, whatever their outcome.
    private(set) var processedBytes: Int64 = 0
    private(set) var currentIndex: Int?
    private(set) var stopRequested = false
    private(set) var finished = false
    /// "About a minute left. " and the like, or nil.
    private(set) var estimatePrefix: String?
    private var shownRemaining: TimeInterval?

    init(plan: CleanPlan, startedAt: Date) {
        steps = plan.steps.enumerated().map { CleanStepRow(index: $0.offset, step: $0.element) }
        totalBytes = plan.plannedItems.reduce(0) { $0 + $1.allocatedSize }
        self.startedAt = startedAt
    }

    static let segments = 40
    /// No estimate before this many seconds.
    fileprivate static let estimateDelay: TimeInterval = 5
    /// The shown estimate never rises by more than this factor at once.
    fileprivate static let maximumRise = 1.5

    // MARK: Events

    mutating func apply(_ event: CleanEvent, now: Date) {
        switch event {
        case .stepStarted(let index, _):
            guard steps.indices.contains(index) else { return }
            steps[index].status = .running
            currentIndex = index
        case .itemStarted:
            break
        case .itemFinished(let report):
            guard let index = steps.firstIndex(where: { $0.step.items.contains { $0.path == report.item.path } }) else { return }
            if steps[index].outcomes[report.item.path] == nil {
                processedBytes += report.item.allocatedSize
                if CleanStepRow.succeeded(report.outcome) { freedBytes += report.item.allocatedSize }
            }
            steps[index].outcomes[report.item.path] = report.outcome
        case .stepFinished(let report):
            guard steps.indices.contains(report.stepIndex) else { return }
            for item in report.items { steps[report.stepIndex].outcomes[item.item.path] = item.outcome }
            steps[report.stepIndex].command = report.command
            steps[report.stepIndex].settle()
        case .finished:
            finished = true
            for index in steps.indices where steps[index].status == .waiting || steps[index].status == .running {
                steps[index].settle()
            }
        }
        updateEstimate(now: now)
    }

    mutating func requestStop() {
        stopRequested = true
    }

    // MARK: Shown values

    /// 0 to 1, by plan size of the finished items.
    var fraction: Double {
        totalBytes > 0 ? min(1, max(0, Double(processedBytes) / Double(totalBytes))) : (finished ? 1 : 0)
    }

    var percentText: String { "\(Int((fraction * 100).rounded(.down)))%" }

    /// Lavender up to the fraction, free after it.
    var segments: [ReviewModel.Segment] {
        (0..<Self.segments).map { Double($0) / Double(Self.segments) < fraction ? .cleanable : .free }
    }

    var stepText: String {
        let n = (currentIndex ?? 0) + 1
        return "Step \(min(n, max(1, steps.count))) of \(steps.count)"
    }

    var stopTitle: String { stopRequested ? "Stopping after this step" : "Stop after this step" }
    var canStop: Bool { !stopRequested && !finished }

    /// While stopping: "Finishing npm cache, then stopping", since a step can take a while. Otherwise the estimate
    /// and how steps run.
    var note: String {
        if stopRequested, !finished, let index = currentIndex, steps.indices.contains(index) {
            return "Finishing \(steps[index].name), then stopping"
        }
        return (estimatePrefix ?? "") + "Each step finishes before the next one starts."
    }

    // MARK: Estimate

    /// After the first 5 seconds, from the rate so far. A new value never shows more than 50% above the last one.
    mutating func updateEstimate(now: Date) {
        let elapsed = now.timeIntervalSince(startedAt)
        guard !finished, elapsed >= Self.estimateDelay, processedBytes > 0, processedBytes < totalBytes else {
            if finished { estimatePrefix = nil }
            return
        }
        var remaining = Double(totalBytes - processedBytes) * elapsed / Double(processedBytes)
        if let shown = shownRemaining { remaining = min(remaining, shown * Self.maximumRise) }
        shownRemaining = remaining
        estimatePrefix = Self.estimateText(remaining)
    }

    static func estimateText(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "Less than a minute left. " }
        let minutes = Int((seconds / 60).rounded())
        return minutes <= 1 ? "About a minute left. " : "About \(minutes) minutes left. "
    }

    /// The estimate in seconds as last shown (tests).
    var shownRemainingSeconds: TimeInterval? { shownRemaining }
}
