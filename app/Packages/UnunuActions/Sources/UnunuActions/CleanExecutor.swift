// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import os
import UnunuRules
import UnunuSafety

/// Runs a clean plan: the steps exactly in plan order, the final check immediately before every file item, a fresh
/// in-use check before every command. Touches only the paths in the plan, and only through `fileOps` and `runner`.
///
/// A failure never stops the run. The user's Stop (`stopAfterCurrentStep`) lets the running step finish, all of its
/// items or its command until it exits by itself, and starts no later step. A hard cancel (`cancel`, only when
/// nobody listens any more) stops between items and before each command; an item that started always finishes, and
/// a running command is terminated by the runner.
public struct CleanExecutor: Sendable {
    public typealias RuntimeLister = @Sendable () async -> SimulatorList

    public let safetyGuard: SafetyGuard
    public let runner: CommandRunner
    public let fileOps: any FileOperations
    /// Asked only before a command step that names a simulator runtime, to check it again (newest, booted).
    public let runtimeLister: RuntimeLister

    public static let cancelledWhileRunning = "Cancelled while running"
    private static let logger = Logger(subsystem: "app.ununu", category: "CleanExecutor")

    public init(guard safetyGuard: SafetyGuard, runner: CommandRunner, fileOps: any FileOperations = LiveFileOperations(),
                runtimeLister: @escaping RuntimeLister = { await SystemSnapshotter.runtimes() }) {
        self.safetyGuard = safetyGuard
        self.runner = runner
        self.fileOps = fileOps
        self.runtimeLister = runtimeLister
    }

    public func run(_ plan: CleanPlan) -> AsyncStream<CleanEvent> {
        run(plan, cancellation: CleanCancellation())
    }

    /// As `run(_:)`, cancellable through `cancellation`. A consumer that stops listening also cancels the run.
    public func run(_ plan: CleanPlan, cancellation: CleanCancellation) -> AsyncStream<CleanEvent> {
        AsyncStream { continuation in
            let task = Task {
                let report = await execute(plan, cancellation: cancellation) { continuation.yield($0) }
                continuation.yield(.finished(report))
                continuation.finish()
            }
            cancellation.attach(task)
            continuation.onTermination = { termination in
                if case .cancelled = termination { cancellation.cancel() }
            }
        }
    }

    // MARK: Run

    func execute(_ plan: CleanPlan, cancellation: CleanCancellation, emit: (CleanEvent) -> Void) async -> CleanRunReport {
        let startedAt = Date()
        let skippedBeforeRun = (plan.skipped + plan.adminOnly).map { item -> ItemReport in
            let reason: String = switch item.method {
            case .skipped(let reason): reason
            case .adminOnly(let command): "Needs an administrator; run in Terminal: \(command)"
            default: "Not planned"
            }
            return ItemReport(item: item, outcome: .skipped(reason), startedAt: startedAt, finishedAt: startedAt)
        }

        var steps: [StepReport] = []
        var stoppedEarly = false
        var touched: Set<String> = []
        for (index, step) in plan.steps.enumerated() {
            emit(.stepStarted(index, step))
            let report: StepReport
            if cancellation.stopsBeforeNextStep {
                // Stopped: this step never starts, and nothing in it is touched.
                stoppedEarly = true
                report = Self.notStarted(step, index: index, emit: emit)
            } else {
                report = switch step.kind {
                case .files: await runFiles(step, index: index, touched: &touched, cancellation: cancellation, emit: emit)
                case .command: await runCommand(step, index: index, touched: touched, cancellation: cancellation, emit: emit)
                }
            }
            steps.append(report)
            emit(.stepFinished(report))
        }

        let removed = steps.flatMap(\.items).reduce(Int64(0)) { sum, report in
            switch report.outcome {
            case .trashed, .deleted, .commandSucceeded: sum + report.item.allocatedSize
            default: sum
            }
        }
        return CleanRunReport(steps: steps, skippedBeforeRun: skippedBeforeRun, startedAt: startedAt, finishedAt: Date(),
                              cancelled: cancellation.isCancelled || stoppedEarly, removedBytesEstimate: removed)
    }

    /// A step that never started because the run was stopped: every item `.cancelled`.
    private static func notStarted(_ step: PlanStep, index: Int, emit: (CleanEvent) -> Void) -> StepReport {
        let now = Date()
        let reports = step.items.map { ItemReport(item: $0, outcome: .cancelled, startedAt: now, finishedAt: now) }
        reports.forEach { emit(.itemFinished($0)) }
        return StepReport(stepIndex: index, step: step, command: nil, items: reports)
    }

    private func runFiles(_ step: PlanStep, index: Int, touched: inout Set<String>, cancellation: CleanCancellation,
                          emit: (CleanEvent) -> Void) async -> StepReport {
        var reports: [ItemReport] = []
        for item in step.items {
            let startedAt = Date()
            func finish(_ outcome: ItemOutcome) {
                let report = ItemReport(item: item, outcome: outcome, startedAt: startedAt, finishedAt: Date())
                reports.append(report)
                emit(.itemFinished(report))
            }
            if cancellation.isCancelled {
                finish(.cancelled)
                continue
            }
            emit(.itemStarted(item))

            let method: RemovalMethod
            switch item.method {
            case .trash: method = .trash
            case .delete: method = .delete
            default:
                finish(.skipped("Not a file step item"))
                continue
            }
            let selected = item.selected
            let decision = await safetyGuard.finalCheck(RemovalRequest(result: selected.result, rule: selected.rule, method: method),
                                                        result: selected.result, rule: selected.rule, now: Date(),
                                                        ignoringFolderDates: touched)
            if case .denied(let reason) = decision {
                finish(.skipped(reason.plainText))
                continue
            }
            // Still before touching anything: a cancel that arrived during the check stops here.
            if cancellation.isCancelled {
                finish(.cancelled)
                continue
            }

            let fileOps = self.fileOps, path = item.path
            // From here the parent folder's date changes because of this run, not because of the user.
            touched.insert((path as NSString).deletingLastPathComponent)
            do {
                if method == .trash {
                    let trashPath = try await OffPool.run { try fileOps.moveToTrash(path) }
                    finish(.trashed(trashPath: trashPath))
                } else {
                    try await OffPool.run { try fileOps.deleteRecursively(path) }
                    finish(.deleted)
                }
            } catch {
                finish(.failed("\(error)"))
            }
        }
        return StepReport(stepIndex: index, step: step, command: nil, items: reports)
    }

    private func runCommand(_ step: PlanStep, index: Int, touched: Set<String>, cancellation: CleanCancellation,
                            emit: (CleanEvent) -> Void) async -> StepReport {
        let startedAt = Date()
        func finishAll(_ outcome: ItemOutcome, command: CommandResult? = nil) -> StepReport {
            let reports = step.items.map { ItemReport(item: $0, outcome: outcome, startedAt: startedAt, finishedAt: Date()) }
            reports.forEach { emit(.itemFinished($0)) }
            return StepReport(stepIndex: index, step: step, command: command, items: reports)
        }
        guard let command = step.command else { return finishAll(.failed("No command in this step")) }
        if cancellation.isCancelled { return finishAll(.cancelled) }
        step.items.forEach { emit(.itemStarted($0)) }

        if let reason = await commandBlocker(step, command: command, touched: touched) { return finishAll(.skipped(reason)) }
        if cancellation.isCancelled { return finishAll(.cancelled) }

        // The final check for commands: the exact command from the compiled list, its tool where it belongs.
        let executable: String
        do {
            executable = try runner.check(tool: command.tool, arguments: command.arguments)
        } catch {
            Self.logger.error("Refused command \(command.tool, privacy: .public): \(String(describing: error), privacy: .public)")
            return finishAll(.skipped(DenyReason.commandNotAllowed.plainText))
        }
        if let reason = safetyGuard.checkCommand(tool: command.tool, executable: executable, arguments: command.arguments) {
            Self.logger.error("Refused command \(command.tool, privacy: .public) at \(executable, privacy: .public): \(reason.plainText, privacy: .public)")
            return finishAll(.skipped(reason.plainText))
        }
        do {
            let result = try await runner.run(tool: command.tool, executable: executable, arguments: command.arguments)
            if result.exitCode == 0 && !result.timedOut { return finishAll(.commandSucceeded, command: result) }
            return finishAll(.failed(Self.failureText(result)), command: result)
        } catch is CancellationError {
            return finishAll(.failed(Self.cancelledWhileRunning))
        } catch {
            return finishAll(.failed("\(error)"))
        }
    }

    /// Why the command must not run now, or nil. A fresh process list and fresh modification dates, as in the final
    /// check; for a runtime command a fresh runtime list too.
    private func commandBlocker(_ step: PlanStep, command: PlannedCommand, touched: Set<String>) async -> String? {
        let now = Date()
        let namesRuntime = step.items.contains { item in
            item.selected.rule.action.steps.contains { step in
                if case .command(let c) = step { c.run.first == command.tool && c.run.contains(AllowedCommands.runtimeIdentifierPlaceholder) } else { false }
            }
        }
        var snapshot = SystemSnapshot(processes: SystemSnapshotter.processes(), takenAt: now)
        if namesRuntime {
            snapshot.add(await runtimeLister())
        }
        let checker = InUseChecker(snapshot: snapshot, now: now)

        for item in step.items {
            let rule = item.selected.rule
            for case .command(let c) in rule.action.steps where c.run.first == command.tool {
                if let gone = c.requiresRunning.first(where: { !CleanPlanner.isRunning($0, snapshot) }) {
                    return "\(gone) is not running"
                }
            }
            if case .inUse(let reasons) = checker.state(for: SafetyGuard.freshDates(item.selected.result, ignoringFolderDates: touched), rule: rule) {
                return reasons.map(\.plainText).joined(separator: "; ")
            }
            if namesRuntime {
                let runtimes = checker.runtimes(covering: item.path)
                guard runtimes.count == 1, command.arguments.contains(runtimes[0].identifier) else {
                    return InUseReason.unknownRuntime.plainText
                }
            }
        }
        return nil
    }

    fileprivate static func failureText(_ result: CommandResult) -> String {
        let stderr = result.stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
        let head: String
        if result.timedOut {
            head = "Timed out after \(Int(result.duration)) seconds"
        } else if let code = result.exitCode {
            head = "Exit code \(code)"
        } else {
            head = "Ended by a signal"
        }
        return stderr.isEmpty ? head : head + ": " + stderr
    }
}
