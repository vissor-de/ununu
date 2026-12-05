// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import os

// What happened when a clean plan ran.

public enum ItemOutcome: Sendable, Codable, Equatable {
    case trashed(trashPath: String)
    case deleted
    case commandSucceeded
    case failed(String)
    /// Refused right before removal (final check, in use, tool gone); the item was not touched.
    case skipped(String)
    /// The run was cancelled before the item started; it was not touched.
    case cancelled
}

public struct ItemReport: Sendable, Codable, Equatable {
    public var item: PlanItem
    public var outcome: ItemOutcome
    public var startedAt: Date
    public var finishedAt: Date

    public init(item: PlanItem, outcome: ItemOutcome, startedAt: Date, finishedAt: Date) {
        self.item = item
        self.outcome = outcome
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

public struct StepReport: Sendable, Codable, Equatable {
    public var stepIndex: Int
    public var step: PlanStep
    /// Only for command steps whose command was started.
    public var command: CommandResult?
    public var items: [ItemReport]

    public init(stepIndex: Int, step: PlanStep, command: CommandResult?, items: [ItemReport]) {
        self.stepIndex = stepIndex
        self.step = step
        self.command = command
        self.items = items
    }
}

public struct CleanRunReport: Sendable, Codable, Equatable {
    public var steps: [StepReport]
    /// The plan's skipped and admin-only items, never touched.
    public var skippedBeforeRun: [ItemReport]
    public var startedAt: Date
    public var finishedAt: Date
    public var cancelled: Bool
    /// Allocated size of trashed, deleted and command-succeeded items. An estimate: CleanSession measures the real
    /// gain from free space before and after.
    public var removedBytesEstimate: Int64

    public init(steps: [StepReport], skippedBeforeRun: [ItemReport], startedAt: Date, finishedAt: Date, cancelled: Bool,
                removedBytesEstimate: Int64) {
        self.steps = steps
        self.skippedBeforeRun = skippedBeforeRun
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.cancelled = cancelled
        self.removedBytesEstimate = removedBytesEstimate
    }
}

public enum CleanEvent: Sendable, Codable, Equatable {
    case stepStarted(Int, PlanStep)
    case itemStarted(PlanItem)
    case itemFinished(ItemReport)
    case stepFinished(StepReport)
    case finished(CleanRunReport)
}

/// Stops a running clean, in one of two ways.
///
/// - `stopAfterCurrentStep()` is the user's Stop: the step that is running goes on to its end (every one of its
///   items, or its command until it exits by itself), and no later step starts. Nothing is ever terminated.
/// - `cancel()` is for when nobody listens any more (the consumer of the event stream went away): the run stops
///   between items and before each command, an item that started finishes, and a running command is terminated.
///
/// Calling either twice does nothing more.
public final class CleanCancellation: Sendable {
    private struct State {
        var cancelled = false
        var stopAfterStep = false
        var task: Task<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    /// The hard cancel: see `cancel()`.
    public var isCancelled: Bool { state.withLock { $0.cancelled } }

    /// No further step may start: the user stopped, or the run was cancelled.
    public var stopsBeforeNextStep: Bool { state.withLock { $0.cancelled || $0.stopAfterStep } }

    /// The user's Stop: the running step finishes, nothing after it starts. Never terminates a command.
    public func stopAfterCurrentStep() {
        state.withLock { $0.stopAfterStep = true }
    }

    public func cancel() {
        let task = state.withLock { state -> Task<Void, Never>? in
            state.cancelled = true
            return state.task
        }
        task?.cancel()
    }

    func attach(_ task: Task<Void, Never>) {
        let cancelled = state.withLock { state -> Bool in
            state.task = task
            return state.cancelled
        }
        if cancelled { task.cancel() }
    }
}
