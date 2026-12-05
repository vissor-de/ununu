// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuActions
import UnunuRules

/// The six groups of the Review screen, in this order. Only non-empty groups are shown.
enum ReviewGroupKind: CaseIterable, Sendable {
    case reviewFirst, tool, direct, trash, adminOnly, skipped

    var title: String {
        switch self {
        case .reviewFirst: "Review first"
        case .tool: "Cleaned by the tool itself"
        case .direct: "Removed directly"
        case .trash: "Moved to the Trash"
        case .adminOnly: "Needs an admin password"
        case .skipped: "Skipped"
        }
    }

    /// Whether the group's rows have their own checkbox, with Select all and Deselect all in its header.
    var hasCheckboxes: Bool { self == .reviewFirst }

    /// VoiceOver for the header's buttons: "Select all review first items", "Deselect all review first items".
    var selectAllLabel: String { "Select all \(title.lowercased()) items" }
    var deselectAllLabel: String { "Deselect all \(title.lowercased()) items" }

    /// The note after the title. A group with checkboxes has Select all and Deselect all there instead.
    var note: String {
        switch self {
        case .reviewFirst: ""
        case .tool: "safest way"
        case .direct: "rebuildable"
        case .trash: "can be put back"
        case .adminOnly: "not cleaned by Ununu"
        case .skipped: "left as is"
        }
    }
}

/// One Review row. Review first rows are single plan items; the others gather a rule's items (admin rows stay
/// per item, since each has its own Terminal command; skipped rows gather per rule and reason).
struct ReviewRow: Identifiable, Equatable, Sendable {
    var id: String
    var kind: ReviewGroupKind
    var items: [PlanItem]
    var name: String
    var category: RuleCategory
    /// The second line: the command, the regenerate hint, the after text, the reason or the path.
    var detail: String
    /// The exact Terminal command of an admin row.
    var terminalCommand: String?

    /// The rule the row's items come from, for the item tile.
    var ruleId: String? { items.first?.ruleId }
    var bytes: Int64 { items.reduce(0) { $0 + $1.allocatedSize } }
    /// "<n> folders", "<n> files" or "<n> items" for a row that gathers several items.
    var countLine: String? {
        items.count > 1 ? CountedItems.text(items.count, kinds: items.map(\.selected.result.kind)) : nil
    }
}

struct ReviewGroup: Identifiable, Equatable, Sendable {
    var kind: ReviewGroupKind
    var rows: [ReviewRow]
    var id: ReviewGroupKind { kind }
}

/// Everything the Review screen shows, from a clean plan, the ticked Review first items and the Trash switch.
/// Pure: reads no disk.
struct ReviewModel: Equatable, Sendable {
    var plan: CleanPlan
    /// Ids (`PlanItem.id`) of the Review first items the user ticked. Unticked ones are left out of the clean.
    var tickedReview: Set<String> = []
    var emptyTrash = false
    /// Available for important usage and the volume size, read before the plan was made.
    var freeNow: Int64
    var totalBytes: Int64
    /// Items the user included with "Clean anyway", by path: their line, "Changed 3 days ago, included by you".
    var includedNotes: [String: String] = [:]

    // MARK: Groups

    var groups: [ReviewGroup] {
        let rules = Dictionary(plan.plannedItems.map { ($0.ruleId, $0.selected.rule) } +
                               (plan.adminOnly + plan.skipped).map { ($0.ruleId, $0.selected.rule) },
                               uniquingKeysWith: { first, _ in first })
        var rows: [ReviewGroupKind: [ReviewRow]] = [:]
        var commands: [String: PlannedCommand] = [:]
        for step in plan.steps where step.kind == .command {
            if let command = step.command { for item in step.items { commands[item.id] = command } }
        }

        // Review first: one row per planned item of a review rule.
        let review = plan.plannedItems.filter { $0.safety == .review }
        rows[.reviewFirst] = review.map { item in
            ReviewRow(id: item.id, kind: .reviewFirst, items: [item], name: item.ruleName,
                      category: item.selected.rule.category,
                      detail: includedNotes[item.path] ?? PathDisplay.abbreviated(item.path))
        }

        // The rest of the planned items, per rule within each method.
        let others = plan.plannedItems.filter { $0.safety != .review }
        for kind in [ReviewGroupKind.tool, .direct, .trash] {
            let all = others.filter { Self.kind(of: $0) == kind }
            // An item the user included has a row of its own, with its line.
            let included = all.filter { includedNotes[$0.path] != nil }.map { item in
                ReviewRow(id: "\(kind)-" + item.id, kind: kind, items: [item], name: item.ruleName,
                          category: item.selected.rule.category, detail: includedNotes[item.path] ?? "")
            }
            let items = all.filter { includedNotes[$0.path] == nil }
            rows[kind] = included + Dictionary(grouping: items, by: \.ruleId).map { ruleId, items in
                let rule = rules[ruleId]
                let detail: String = switch kind {
                case .tool: commands[items[0].id].map(Self.commandLine) ?? ""
                case .direct: items[0].regenerate ?? rule?.after ?? ""
                default: rule?.after ?? ""
                }
                return ReviewRow(id: "\(kind)-\(ruleId)", kind: kind, items: items, name: items[0].ruleName,
                                 category: rule?.category ?? .system, detail: detail)
            }
        }

        rows[.adminOnly] = plan.adminOnly.map { item in
            let command: String = if case .adminOnly(let terminal) = item.method { terminal } else { "" }
            return ReviewRow(id: "admin-" + item.id, kind: .adminOnly, items: [item], name: item.ruleName,
                             category: item.selected.rule.category, detail: command, terminalCommand: command)
        }

        let skipped = Dictionary(grouping: plan.skipped) { item -> String in
            let reason: String = if case .skipped(let text) = item.method { text } else { "" }
            return item.ruleId + "\u{1F}" + reason
        }
        rows[.skipped] = skipped.map { key, items in
            let reason = String(key.split(separator: "\u{1F}", maxSplits: 1).dropFirst().first ?? "")
            return ReviewRow(id: "skipped-" + key, kind: .skipped, items: items, name: items[0].ruleName,
                             category: items[0].selected.rule.category, detail: reason)
        }

        return ReviewGroupKind.allCases.compactMap { kind in
            let sorted = (rows[kind] ?? []).sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
            return sorted.isEmpty ? nil : ReviewGroup(kind: kind, rows: sorted)
        }
    }

    static func kind(of item: PlanItem) -> ReviewGroupKind? {
        switch item.method {
        case .command: .tool
        case .delete: .direct
        case .trash: .trash
        case .adminOnly: .adminOnly
        case .skipped: .skipped
        }
    }

    /// "npm cache clean --force": the tool's name and its arguments.
    fileprivate static func commandLine(_ command: PlannedCommand) -> String {
        ([command.tool] + command.arguments).joined(separator: " ")
    }

    // MARK: Ticks

    /// The ids of the rows in groups with checkboxes (Review first): every planned review-level item.
    var tickableIDs: Set<String> { Set(plan.plannedItems.filter { $0.safety == .review }.map(\.id)) }

    /// Review opens with exactly what was ticked in Cleanable: the planned review items whose id is in the Cleanable
    /// selection. Nothing else starts ticked.
    static func ticked(plan: CleanPlan, selection: Set<String>) -> Set<String> {
        Set(plan.plannedItems.filter { $0.safety == .review }.map(\.id)).intersection(selection)
    }

    /// The ids of a group's rows that have a checkbox; empty for groups without.
    func tickableIDs(in kind: ReviewGroupKind) -> Set<String> {
        kind.hasCheckboxes ? tickableIDs : []
    }

    /// Select all in a group's header: every row of the group ticked.
    mutating func selectAll(in kind: ReviewGroupKind) { tickedReview.formUnion(tickableIDs(in: kind)) }

    /// Deselect all in a group's header: every row of the group unticked.
    mutating func deselectAll(in kind: ReviewGroupKind) { tickedReview.subtract(tickableIDs(in: kind)) }

    func canSelectAll(in kind: ReviewGroupKind) -> Bool { !tickableIDs(in: kind).isSubset(of: tickedReview) }
    func canDeselectAll(in kind: ReviewGroupKind) -> Bool { !tickableIDs(in: kind).isDisjoint(with: tickedReview) }

    // MARK: Totals

    /// The planned items that will run: everything planned except Review first items that are not ticked.
    var itemsToClean: [PlanItem] {
        plan.plannedItems.filter { $0.safety != .review || tickedReview.contains($0.id) }
    }

    /// Bytes that will be cleaned. Admin-only and skipped items never count.
    var cleanBytes: Int64 { itemsToClean.reduce(0) { $0 + $1.allocatedSize } }

    /// What goes to the Trash; it frees space only once the Trash is emptied.
    var trashBytes: Int64 {
        itemsToClean.filter { $0.method == .trash }.reduce(0) { $0 + $1.allocatedSize }
    }

    /// Free now, plus tool and direct removals, plus Trash moves only when the Trash is emptied afterwards.
    var freeAfter: Int64 {
        let immediate = cleanBytes - trashBytes
        return min(totalBytes, freeNow + immediate + (emptyTrash ? trashBytes : 0))
    }

    /// "Up to 4.4 GB frees up when you empty the Trash", when the switch is off and something goes to the Trash.
    var trashNote: String? {
        guard !emptyTrash, trashBytes > 0 else { return nil }
        return SizeLabels.freesWhenTrashIsEmptied(trashBytes)
    }

    var canClean: Bool { !itemsToClean.isEmpty }

    /// The plan to run: unticked Review first items removed, empty steps dropped, the estimate recomputed.
    var planToRun: CleanPlan {
        var result = plan
        let keep = Set(itemsToClean.map(\.id))
        result.steps = plan.steps.compactMap { step in
            var step = step
            step.items = step.items.filter { keep.contains($0.id) }
            return step.items.isEmpty ? nil : step
        }
        result.estimatedBytes = cleanBytes
        return result
    }

    // MARK: Bars

    static let segments = 40

    enum Segment: Equatable, Sendable { case used, cleanable, free }

    /// Free now: used, then free.
    var nowSegments: [Segment] {
        let used = fraction(totalBytes - freeNow)
        return (0..<Self.segments).map { Double($0) / Double(Self.segments) < used ? .used : .free }
    }

    /// Free after: used, the part this clean frees in lavender, then free.
    var afterSegments: [Segment] {
        let usedNow = fraction(totalBytes - freeNow)
        let usedAfter = fraction(totalBytes - freeAfter)
        return (0..<Self.segments).map { index in
            let f = Double(index) / Double(Self.segments)
            return f < usedAfter ? .used : f < usedNow ? .cleanable : .free
        }
    }

    private func fraction(_ bytes: Int64) -> Double {
        totalBytes > 0 ? min(1, max(0, Double(bytes) / Double(totalBytes))) : 0
    }
}

extension PlanItem: @retroactive Identifiable {
    /// The same id as the CleanableItem it was planned from.
    public var id: String { CleanableItem.id(ruleId: ruleId, path: path) }
}
