// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules
import UnunuSafety

// Runs a rule library against this Mac and reports what the safety layer says about every match. Read-only:
// it never removes anything and never quits, signals or changes a process.
//
//   swift run -c release ununu-safety audit <rules.json> [--home <path>]   the deny list, per removal step
//   swift run -c release ununu-safety inuse <rules.json> [--home <path>]   in-use checks on a full snapshot

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let usage = "usage: ununu-safety audit|inuse <rules.json> [--home <path>]"
var arguments = Array(CommandLine.arguments.dropFirst())
var homePath: String?
if let flag = arguments.firstIndex(of: "--home") {
    guard flag + 1 < arguments.count else { fail(usage, code: 2) }
    homePath = arguments[flag + 1]
    arguments.removeSubrange(flag...(flag + 1))
}
guard arguments.count == 2, ["audit", "inuse"].contains(arguments[0]) else { fail(usage, code: 2) }
let command = arguments[0]

let url = URL(fileURLWithPath: arguments[1])
guard let data = try? Data(contentsOf: url) else { fail("error: cannot read \(url.path)", code: 1) }
let library: RuleLibrary
do {
    library = try RuleLoader.load(data: data, appVersion: "0.0.0").library
} catch {
    fail("Invalid: \(error)", code: 1)
}

let home = homePath.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
let context = MatchContext(home: home)
let report: MatchReport
do {
    report = try await RuleMatcher.matchAll(library, context: context) { ruleId in
        FileHandle.standardError.write(Data("matching \(ruleId)\n".utf8))
    }
} catch {
    fail("error: \(error)", code: 1)
}

let rules = Dictionary(library.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

func padded(_ text: String, _ width: Int) -> String {
    text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
}

if command == "inuse" {
    let snapshot = await SystemSnapshotter.take()
    let checker = InUseChecker(snapshot: snapshot, now: Date())
    let dates = ISO8601DateFormatter()
    let gigabytes = { (bytes: Int64) in String(format: "%.1f GB", Double(bytes) / 1_000_000_000) }

    print("Rules file: \(url.standardizedFileURL.path)")
    print("Home:       \(home.path)")
    print("Results:    \(report.results.count)")
    print("Processes:  \(snapshot.processes.count) of this user, \(snapshot.processes.filter { $0.cwd != nil }.count) with a known working folder")
    print("Simulator runtimes (\(snapshot.runtimes.count)):")
    for runtime in snapshot.runtimes {
        print("  \(runtime.identifier)  \(padded(runtime.platform, 8)) \(padded(runtime.version, 6)) build \(runtime.build ?? "?")"
            + "  last used \(runtime.lastUsedAt.map { dates.string(from: $0) } ?? "never")"
            + "  \(runtime.sizeBytes.map(gigabytes) ?? "size unknown")")
        print("    \(runtime.path ?? "no path")")
    }
    let booted = snapshot.runtimes.filter { snapshot.bootedRuntimeIdentifiers.contains($0.identifier) }
    print("Booted runtimes (\(booted.count)): \(booted.map { "\($0.platform) \($0.version)" }.joined(separator: ", "))")
    print("Notes (\(snapshot.notes.count)):")
    snapshot.notes.forEach { print("  \($0)") }

    var free: [String: Int] = [:], used: [String: Int] = [:]
    var lines: [String] = []
    for result in report.results {
        guard let rule = rules[result.ruleId] else { continue }
        switch checker.state(for: result, rule: rule) {
        case .free:
            free[rule.id, default: 0] += 1
        case .inUse(let reasons):
            used[rule.id, default: 0] += 1
            lines.append("  \(padded(rule.id, 24)) \(padded(gigabytes(result.allocatedSize), 8)) \(result.path)\n"
                + reasons.map { "    - \($0.plainText)" }.joined(separator: "\n"))
        }
    }
    print("Per rule:")
    print("  \(padded("rule", 24)) \(padded("free", 6)) in use")
    for rule in library.rules where free[rule.id] != nil || used[rule.id] != nil {
        print("  \(padded(rule.id, 24)) \(padded(String(free[rule.id] ?? 0), 6)) \(used[rule.id] ?? 0)")
    }
    print("  \(padded("total", 24)) \(padded(String(free.values.reduce(0, +)), 6)) \(used.values.reduce(0, +))")
    print("In use (\(lines.count)):")
    lines.forEach { print($0) }
    exit(0)
}

let safetyGuard = SafetyGuard(home: home)

struct Tally {
    var allowed = 0, denied = 0, command = 0, none = 0
}
var tallies: [String: Tally] = [:]
var deniedLines: [String] = []

for result in report.results {
    guard let rule = rules[result.ruleId] else { continue }
    var tally = tallies[rule.id] ?? Tally()
    // Every step the rule would use: the preferred one, then the fallback.
    for (label, step) in [("preferred", rule.action.preferred), ("fallback", rule.action.fallback)] {
        guard let step else { continue }
        let method: RemovalMethod
        switch step {
        case .command: tally.command += 1; continue  // commands are checked right before they run
        case .none: tally.none += 1; continue
        case .trash: method = .trash
        case .delete: method = .delete
        }
        switch safetyGuard.check(RemovalRequest(result: result, rule: rule, method: method)) {
        case .allowed:
            tally.allowed += 1
        case .denied(let reason):
            tally.denied += 1
            deniedLines.append("  \(padded(rule.id, 24)) \(padded(label + " " + method.rawValue, 16)) \(result.path)\n"
                + "    \(reason.plainText)")
        }
    }
    tallies[rule.id] = tally
}

print("Rules file: \(url.standardizedFileURL.path)")
print("Home:       \(home.path)")
print("Results:    \(report.results.count)")
print("Checks per rule (one per trash or delete step; command steps are checked right before they run):")
print("  \(padded("rule", 24)) \(padded("allowed", 8)) \(padded("denied", 7)) \(padded("command", 8)) none")
for rule in library.rules {
    guard let tally = tallies[rule.id] else { continue }
    print("  \(padded(rule.id, 24)) \(padded(String(tally.allowed), 8)) \(padded(String(tally.denied), 7)) "
        + "\(padded(String(tally.command), 8)) \(tally.none)")
}
let total = tallies.values.reduce(Tally()) { Tally(allowed: $0.allowed + $1.allowed, denied: $0.denied + $1.denied,
                                                   command: $0.command + $1.command, none: $0.none + $1.none) }
print("  \(padded("total", 24)) \(padded(String(total.allowed), 8)) \(padded(String(total.denied), 7)) "
    + "\(padded(String(total.command), 8)) \(total.none)")
print("Denied (\(deniedLines.count)):")
deniedLines.forEach { print($0) }
print("Match errors (\(report.errors.count)):")
for error in report.errors { print("  \(error.ruleId): \(error.message)") }
