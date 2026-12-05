// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuActions
import UnunuRules
import UnunuSafety

// Builds the clean plan for this Mac and dry-runs it. Read-only: it never runs a command, never removes, moves or
// changes anything, and never quits or signals a process. There is no option to execute the plan.
//
//   swift run -c release ununu-actions plan <rules.json> [--home <path>] [--runtimes]
//
// --runtimes also lists Xcode's simulator runtimes (`xcrun simctl runtime list -j`, read-only). Without it no xcrun is
// started, and runtime-like matches cannot be mapped, so they count as in use and are not selected.
//
// Selection: every match whose in-use state is free, as if the user ticked everything allowed.
//
//   swift run ununu-actions history [--dir <folder>]
//
// Prints the history (default ~/Library/Application Support/Ununu). Only reads, except that a corrupt history file is
// set aside as the store always does.
//
//   swift run ununu-actions fixture-demo
//
// Runs a real clean, but only inside a fixture it builds in a temporary folder, with a fixture Trash and fake tools,
// then removes the fixture. It never touches anything outside that folder and never starts a real tool.

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let usage = "usage: ununu-actions plan <rules.json> [--home <path>] [--runtimes] | history [--dir <folder>] | fixture-demo"
var arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["fixture-demo"] { exit(await fixtureDemo()) }
if arguments.first == "history" {
    switch Array(arguments.dropFirst()) {
    case []: exit(printHistory(HistoryStore.standard))
    case let rest where rest.count == 2 && rest[0] == "--dir":
        exit(printHistory(HistoryStore(directory: URL(fileURLWithPath: rest[1], isDirectory: true))))
    default: fail(usage, code: 2)
    }
}
let includeRuntimes = arguments.contains("--runtimes")
arguments.removeAll { $0 == "--runtimes" }
var homePath: String?
if let flag = arguments.firstIndex(of: "--home") {
    guard flag + 1 < arguments.count else { fail(usage, code: 2) }
    homePath = arguments[flag + 1]
    arguments.removeSubrange(flag...(flag + 1))
}
guard arguments.count == 2, arguments[0] == "plan" else { fail(usage, code: 2) }

let url = URL(fileURLWithPath: arguments[1])
guard let data = try? Data(contentsOf: url) else { fail("error: cannot read \(url.path)", code: 1) }
let library: RuleLibrary
do {
    library = try RuleLoader.load(data: data, appVersion: "0.0.0").library
} catch {
    fail("Invalid: \(error)", code: 1)
}

let home = homePath.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
let now = Date()
let report: MatchReport
do {
    report = try await RuleMatcher.matchAll(library, context: MatchContext(home: home, now: now)) { ruleId in
        FileHandle.standardError.write(Data("matching \(ruleId)\n".utf8))
    }
} catch {
    fail("error: \(error)", code: 1)
}

let rules = Dictionary(library.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
let snapshot = await SystemSnapshotter.take(includeRuntimes: includeRuntimes)
let checker = InUseChecker(snapshot: snapshot, now: now)
let selection = report.results.compactMap { result -> SelectedItem? in
    guard let rule = rules[result.ruleId], checker.state(for: result, rule: rule) == .free else { return nil }
    return SelectedItem(result: result, rule: rule)
}
let resolver = ToolResolver()
let plan = CleanPlanner.plan(selection, snapshot: snapshot, resolver: resolver, now: now)
let safetyGuard = SafetyGuard(home: home)
let dryRun = await CleanPlanner.dryRun(plan, guard: safetyGuard)
let decisions = Dictionary(dryRun.items.map { ($0.item.path + "\u{0}" + $0.item.ruleId, $0.decision) },
                           uniquingKeysWith: { first, _ in first })

// MARK: Output

let homePrefix = home.standardizedFileURL.path
func shown(_ path: String) -> String {
    for prefix in [homePrefix, "/private" + homePrefix] where path == prefix || path.hasPrefix(prefix + "/") {
        return "~" + path.dropFirst(prefix.count)
    }
    return path
}
func size(_ bytes: Int64) -> String {
    let text = String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    return String(repeating: " ", count: max(0, 8 - text.count)) + text
}
func methodText(_ method: PlannedMethod) -> String {
    switch method {
    case .trash: "trash"
    case .delete: "delete"
    case .command: "command"
    case .adminOnly: "admin only"
    case .skipped: "skipped"
    }
}
func decisionText(_ item: PlanItem) -> String {
    switch decisions[item.path + "\u{0}" + item.ruleId] {
    case .allowed?: "final check: allowed"
    case .denied(let reason)?: "final check: DENIED, \(reason.plainText)"
    case nil: "final check: not run"
    }
}

print("Rules file: \(url.standardizedFileURL.path)")
print("Home:       \(home.path)")
print("Results:    \(report.results.count), selected (free): \(selection.count)")
print("Tool PATH:  \(resolver.pathEnvironment)")
print("Runtimes:   \(includeRuntimes ? "\(snapshot.runtimes.count) listed" : "not listed (no --runtimes, xcrun not started)")")
print("Nothing is executed: plan and dry run only.")
print("")
print("Steps (\(plan.steps.count)), in execution order:")
for (index, step) in plan.steps.enumerated() {
    print("\(index + 1). stage \(step.stage)  \(step.kind.rawValue)  \(step.ruleId)  (\(step.items.count) item\(step.items.count == 1 ? "" : "s"), \(size(step.items.reduce(0) { $0 + $1.allocatedSize }).trimmingCharacters(in: .whitespaces)))")
    if let command = step.command {
        print("   command: \(([command.executable] + command.arguments).joined(separator: " "))")
    }
    for item in step.items {
        var line = "   - \(methodText(item.method))  \(size(item.allocatedSize))  \(shown(item.path))"
        if item.sharedElsewhereBytes > 0 { line += "  (+\(size(item.sharedElsewhereBytes).trimmingCharacters(in: .whitespaces)) shared elsewhere, not counted)" }
        print(line)
        print("     \(decisionText(item))" + (item.regenerate.map { "; get it back: \($0)" } ?? ""))
    }
}
print("")
print("Skipped (\(plan.skipped.count)):")
for item in plan.skipped {
    if case .skipped(let reason) = item.method {
        print("   - \(item.ruleId)  \(size(item.allocatedSize))  \(shown(item.path))  - \(reason)")
    }
}
print("")
let notSelected = report.results.compactMap { result -> (RuleMatchResult, [InUseReason])? in
    guard let rule = rules[result.ruleId], case .inUse(let reasons) = checker.state(for: result, rule: rule) else { return nil }
    return (result, reasons)
}.sorted { $0.0.allocatedSize > $1.0.allocatedSize }
print("Not selected, in use (\(notSelected.count), \(size(notSelected.reduce(0) { $0 + $1.0.allocatedSize }).trimmingCharacters(in: .whitespaces))):")
for (result, reasons) in notSelected {
    print("   - \(result.ruleId)  \(size(result.allocatedSize))  \(shown(result.path))  - \(reasons.map(\.plainText).joined(separator: "; "))")
}
print("")
print("Admin only, not run by the app (\(plan.adminOnly.count)):")
for item in plan.adminOnly {
    if case .adminOnly(let command) = item.method {
        print("   - \(item.ruleId)  \(size(item.allocatedSize))  \(shown(item.path))")
        print("     Terminal: \(command)")
    }
}
print("")
let commandItems = plan.plannedItems.filter { if case .command = $0.method { true } else { false } }
let fileItems = plan.plannedItems.count - commandItems.count
print("Totals:")
print("   planned items:       \(plan.plannedItems.count) (\(fileItems) files, \(commandItems.count) by command, \(plan.steps.filter { $0.kind == .command }.count) command steps)")
print("   estimated:           up to \(size(plan.estimatedBytes).trimmingCharacters(in: .whitespaces))")
print("   dry run would remove: up to \(size(dryRun.wouldRemoveBytes).trimmingCharacters(in: .whitespaces))")
print("   dry run skips now:   \(dryRun.wouldSkipNow)")
print("   skipped:             \(plan.skipped.count)")
print("   admin only:          \(plan.adminOnly.count) (\(size(plan.adminOnly.reduce(0) { $0 + $1.allocatedSize }).trimmingCharacters(in: .whitespaces)))")
