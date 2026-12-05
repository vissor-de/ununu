// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules
import UnunuSafety

// The clean plan: what will happen to every selected item, in which order, before anything happens.
// docs/04-safety-model.md "Clean order" and "Clean plan and dry run".

/// One match the user ticked, with its rule.
public struct SelectedItem: Sendable, Codable, Equatable {
    public var result: RuleMatchResult
    public var rule: Rule

    public init(result: RuleMatchResult, rule: Rule) {
        self.result = result
        self.rule = rule
    }
}

public enum PlannedMethod: Sendable, Codable, Equatable {
    case trash
    case delete
    /// `executable` is the resolved absolute path; `arguments` have `{runtimeIdentifier}` filled in.
    case command(tool: String, executable: String, arguments: [String])
    /// Not run by the app: shown with the exact command the user can run in Terminal.
    case adminOnly(terminalCommand: String)
    case skipped(reason: String)
}

public struct PlanItem: Sendable, Codable, Equatable {
    public var ruleId: String
    public var ruleName: String
    public var path: String
    public var allocatedSize: Int64
    public var sharedElsewhereBytes: Int64
    public var stage: Int
    public var safety: SafetyLevel
    public var method: PlannedMethod
    public var regenerate: String?
    /// The match and rule the item was planned from, for the final check right before removal.
    public var selected: SelectedItem

    public init(selected: SelectedItem, method: PlannedMethod) {
        self.ruleId = selected.rule.id
        self.ruleName = selected.rule.name
        self.path = selected.result.path
        self.allocatedSize = selected.result.allocatedSize
        self.sharedElsewhereBytes = selected.result.sharedElsewhereBytes
        self.stage = selected.rule.stage
        self.safety = selected.rule.safety
        self.method = method
        self.regenerate = selected.rule.regenerate
        self.selected = selected
    }
}

public struct PlannedCommand: Sendable, Codable, Equatable {
    public var tool: String
    /// Absolute.
    public var executable: String
    public var arguments: [String]

    public init(tool: String, executable: String, arguments: [String]) {
        self.tool = tool
        self.executable = executable
        self.arguments = arguments
    }
}

public enum PlanStepKind: String, Sendable, Codable, Equatable {
    /// Trash and delete items of one rule.
    case files
    /// One tool command, for all of a rule's items (or for one item when it names a runtime).
    case command
}

public struct PlanStep: Sendable, Codable, Equatable {
    public var stage: Int
    public var kind: PlanStepKind
    public var ruleId: String
    /// Largest first.
    public var items: [PlanItem]
    /// Only for command steps.
    public var command: PlannedCommand?

    public init(stage: Int, kind: PlanStepKind, ruleId: String, items: [PlanItem], command: PlannedCommand? = nil) {
        self.stage = stage
        self.kind = kind
        self.ruleId = ruleId
        self.items = items
        self.command = command
    }
}

public struct CleanPlan: Sendable, Codable, Equatable {
    /// In execution order.
    public var steps: [PlanStep]
    public var skipped: [PlanItem]
    public var adminOnly: [PlanItem]
    /// Allocated size of the planned items, never counting bytes shared elsewhere. Shown as "up to".
    public var estimatedBytes: Int64
    public var createdAt: Date

    public init(steps: [PlanStep], skipped: [PlanItem], adminOnly: [PlanItem], estimatedBytes: Int64, createdAt: Date) {
        self.steps = steps
        self.skipped = skipped
        self.adminOnly = adminOnly
        self.estimatedBytes = estimatedBytes
        self.createdAt = createdAt
    }

    /// Every planned item, in execution order.
    public var plannedItems: [PlanItem] { steps.flatMap(\.items) }
}
