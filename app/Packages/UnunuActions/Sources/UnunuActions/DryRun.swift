// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules
import UnunuSafety

public struct DryRunItem: Sendable, Codable, Equatable {
    public var item: PlanItem
    /// From `SafetyGuard.finalCheck` for trash and delete items; `.allowed` for command items.
    public var decision: GuardDecision

    public init(item: PlanItem, decision: GuardDecision) {
        self.item = item
        self.decision = decision
    }
}

public struct DryRunReport: Sendable, Codable, Equatable {
    public var plan: CleanPlan
    /// Every planned item, in execution order.
    public var items: [DryRunItem]
    /// Allocated size of the items the final check allows now.
    public var wouldRemoveBytes: Int64
    /// Planned items the final check refuses now.
    public var wouldSkipNow: Int

    public init(plan: CleanPlan, items: [DryRunItem], wouldRemoveBytes: Int64, wouldSkipNow: Int) {
        self.plan = plan
        self.items = items
        self.wouldRemoveBytes = wouldRemoveBytes
        self.wouldSkipNow = wouldSkipNow
    }
}

extension CleanPlanner {
    /// Asks the final check about every planned item, exactly as a real clean would right before removing it, and
    /// stops there. Read-only: never runs a command and never touches a file.
    public static func dryRun(_ plan: CleanPlan, guard safetyGuard: SafetyGuard) async -> DryRunReport {
        var items: [DryRunItem] = []
        for item in plan.plannedItems {
            let decision: GuardDecision
            switch item.method {
            case .trash, .delete:
                let method: RemovalMethod = item.method == .trash ? .trash : .delete
                let selected = item.selected
                decision = await safetyGuard.finalCheck(RemovalRequest(result: selected.result, rule: selected.rule, method: method),
                                                        result: selected.result, rule: selected.rule, now: Date())
            case .command:
                decision = .allowed
            case .adminOnly, .skipped:
                continue
            }
            items.append(DryRunItem(item: item, decision: decision))
        }
        let allowed = items.filter { $0.decision == .allowed }
        return DryRunReport(plan: plan, items: items, wouldRemoveBytes: allowed.reduce(0) { $0 + $1.item.allocatedSize },
                            wouldSkipNow: items.count - allowed.count)
    }
}
