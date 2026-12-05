// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import os
import UnunuRules
import UnunuSafety

/// Turns a selection into a clean plan. Pure apart from looking tools up in the resolver: it reads no file contents,
/// runs nothing and changes nothing.
public enum CleanPlanner {
    public static let neverRemovedReason = "Never removed"
    public static let noSafeWayReason = "No safe way to remove this right now"
    private static let logger = Logger(subsystem: "app.ununu", category: "CleanPlanner")

    public static func plan(_ selection: [SelectedItem], snapshot: SystemSnapshot, resolver: ToolResolver,
                            now: Date = Date()) -> CleanPlan {
        let checker = InUseChecker(snapshot: snapshot, now: now)
        var planned: [PlanItem] = []
        var skipped: [PlanItem] = []
        var adminOnly: [PlanItem] = []
        /// Items whose command names a runtime get a step of their own.
        var perItemCommand = Set<String>()

        for selected in selection {
            let method = self.method(for: selected, checker: checker, snapshot: snapshot, resolver: resolver)
            let item = PlanItem(selected: selected, method: method.method)
            switch method.method {
            case .skipped: skipped.append(item)
            case .adminOnly: adminOnly.append(item)
            case .trash, .delete, .command:
                planned.append(item)
                if method.perItem { perItemCommand.insert(item.path) }
            }
        }

        // Group into steps.
        struct Key: Hashable {
            var stage: Int
            var kind: PlanStepKind
            var ruleId: String
            var itemPath: String?
        }
        var groups: [Key: [PlanItem]] = [:]
        for item in planned {
            let key: Key
            if case .command = item.method {
                key = Key(stage: item.stage, kind: .command, ruleId: item.ruleId,
                          itemPath: perItemCommand.contains(item.path) ? item.path : nil)
            } else {
                key = Key(stage: item.stage, kind: .files, ruleId: item.ruleId)
            }
            groups[key, default: []].append(item)
        }
        var steps = groups.map { key, items in
            let items = items.sorted(by: largestFirst)
            var command: PlannedCommand?
            if case .command(let tool, let executable, let arguments) = items[0].method {
                command = PlannedCommand(tool: tool, executable: executable, arguments: arguments)
            }
            return PlanStep(stage: key.stage, kind: key.kind, ruleId: key.ruleId, items: items, command: command)
        }
        steps.sort { a, b in
            if a.stage != b.stage { return a.stage < b.stage }
            if a.kind != b.kind { return a.kind == .files }
            if a.ruleId != b.ruleId { return a.ruleId < b.ruleId }
            return largestFirst(a.items[0], b.items[0])
        }

        return CleanPlan(steps: steps, skipped: skipped.sorted(by: listOrder), adminOnly: adminOnly.sorted(by: listOrder),
                         estimatedBytes: planned.reduce(0) { $0 + $1.allocatedSize }, createdAt: now)
    }

    // MARK: One item

    private static func method(for selected: SelectedItem, checker: InUseChecker, snapshot: SystemSnapshot,
                               resolver: ToolResolver) -> (method: PlannedMethod, perItem: Bool) {
        let rule = selected.rule, result = selected.result
        if rule.safety == .never { return (.skipped(reason: neverRemovedReason), false) }
        if case .inUse(let reasons) = checker.state(for: result, rule: rule) {
            return (.skipped(reason: reasons.map(\.plainText).joined(separator: "; ")), false)
        }

        let needsAdmin = rule.needsAdmin || result.requiresAdmin
        for step in rule.action.steps {
            switch step {
            case .command(let command):
                // Commands run as the user; needsAdmin does not apply to them. Only exact commands from the compiled
                // list are planned, and the tool only from the folders that command may be installed in.
                guard let allowed = AllowedCommands.entry(forTemplate: command.run) else {
                    logger.error("Rule \(rule.id, privacy: .public): command not in the allowed list, not planned")
                    continue
                }
                guard let executable = resolver.resolve(allowed),
                      command.requiresRunning.allSatisfy({ isRunning($0, snapshot) }) else { continue }
                var arguments = Array(command.run.dropFirst())
                let placeholder = AllowedCommands.runtimeIdentifierPlaceholder
                let namesRuntime = arguments.contains(placeholder)
                if namesRuntime {
                    let runtimes = checker.runtimes(covering: result.path)
                    guard runtimes.count == 1 else { continue }
                    arguments = arguments.map { $0 == placeholder ? runtimes[0].identifier : $0 }
                }
                guard allowed.matchesResolved(tool: allowed.tool, arguments: arguments) else {
                    logger.error("Rule \(rule.id, privacy: .public): filled-in command does not match its pattern, not planned")
                    continue
                }
                return (.command(tool: allowed.tool, executable: executable, arguments: arguments), namesRuntime)
            case .trash:
                return (needsAdmin ? .adminOnly(terminalCommand: terminalTrashCommand(result.path)) : .trash, false)
            case .delete:
                guard rule.safety == .rebuildable else { continue }
                return (needsAdmin ? .adminOnly(terminalCommand: terminalTrashCommand(result.path)) : .delete, false)
            case .none:
                continue
            }
        }
        return (.skipped(reason: noSafeWayReason), false)
    }

    /// `sudo mv '<path>' "$HOME/.Trash/"`, the path in single quotes with each single quote written as '\''.
    public static func terminalTrashCommand(_ path: String) -> String {
        "sudo mv '" + path.replacingOccurrences(of: "'", with: "'\\''") + "' \"$HOME/.Trash/\""
    }

    static func isRunning(_ name: String, _ snapshot: SystemSnapshot) -> Bool {
        snapshot.processes.contains { $0.processNames.contains(name) }
    }

    fileprivate static func lastComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    fileprivate static func largestFirst(_ a: PlanItem, _ b: PlanItem) -> Bool {
        a.allocatedSize != b.allocatedSize ? a.allocatedSize > b.allocatedSize : a.path < b.path
    }

    fileprivate static func listOrder(_ a: PlanItem, _ b: PlanItem) -> Bool {
        if a.stage != b.stage { return a.stage < b.stage }
        if a.ruleId != b.ruleId { return a.ruleId < b.ruleId }
        return largestFirst(a, b)
    }
}
