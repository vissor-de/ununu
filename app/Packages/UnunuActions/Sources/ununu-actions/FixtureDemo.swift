// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import UnunuActions
import UnunuFixtures
import UnunuRules
import UnunuSafety
import UnunuScan

// fixture-demo: a real clean of a fixture in a temporary folder. Every path it plans is inside that folder, the Trash is
// a folder in it (FixtureTrash), and the only tool it can start is a fake npm script written into it.

private func demoRule(_ id: String, safety: SafetyLevel, stage: Int, match: RuleMatch, preferred: ActionStep? = nil,
                      fallback: ActionStep? = nil, inUse: InUse = InUse(), regenerate: String? = nil) -> Rule {
    Rule(id: id, name: id, category: .developer, explain: "Fixture demo rule.", after: "Nothing, it is a fixture.",
         safety: safety, stage: stage, source: "fixture-demo", regenerate: regenerate, inUse: inUse, match: match,
         action: RuleAction(preferred: preferred, fallback: fallback))
}

private let fixtureDemoRules = RuleLibrary(version: "1.0.0", rules: [
    demoRule("stale-node-modules", safety: .rebuildable, stage: 1,
             match: .dirname(DirnameMatch(names: ["node_modules"], withinMarker: ["package.json"])), preferred: .delete,
             inUse: InUse(staleDays: 14), regenerate: "npm install"),
    demoRule("stale-next-build", safety: .rebuildable, stage: 1,
             match: .dirname(DirnameMatch(names: [".next"], withinMarker: ["package.json"])), preferred: .delete,
             inUse: InUse(staleDays: 14), regenerate: "npm run build"),
    demoRule("stale-rust-target", safety: .rebuildable, stage: 1,
             match: .dirname(DirnameMatch(names: ["target"], withinMarker: ["Cargo.toml"])), preferred: .delete,
             inUse: InUse(staleDays: 14), regenerate: "cargo build"),
    demoRule("npm-cache", safety: .safe, stage: 2, match: .path(PathMatch(paths: ["~/.npm/_cacache"])),
             preferred: .command(CommandStep(run: ["npm", "cache", "clean", "--force"])), fallback: .trash,
             // The final checks read this Mac's real process list; node usually runs somewhere, so only npm is listed.
             inUse: InUse(processes: ["npm"])),
    demoRule("chrome-cache", safety: .safe, stage: 3,
             match: .path(PathMatch(paths: ["~/Library/Caches/Google/Chrome/*/Cache"])), fallback: .trash),
    demoRule("old-installers", safety: .review, stage: 4,
             match: .filetype(FiletypeMatch(folders: ["~/Downloads"], extensions: ["dmg", "pkg"], olderThanDays: 30)),
             fallback: .trash),
])

func fixtureDemo() async -> Int32 {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-demo-\(UUID().uuidString)")
    let manifest: FixtureManifest
    do {
        manifest = try FixtureHome.build(at: root)
    } catch {
        FileHandle.standardError.write(Data("error: cannot build the fixture: \(error)\n".utf8))
        return 1
    }
    // The history lives in its own temporary folder, never in ~/Library/Application Support/Ununu.
    let historyFolder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-history-\(UUID().uuidString)")
    defer {
        do {
            try FixtureHome.remove(at: root)
            print("Fixture removed: \(FileManager.default.fileExists(atPath: root.path) ? "NO, still at \(root.path)" : "yes")")
        } catch {
            print("Fixture NOT removed (\(error)): \(root.path)")
        }
        if historyFolder.lastPathComponent.hasPrefix("ununu-history-") { try? FileManager.default.removeItem(at: historyFolder) }
        print("History folder removed: \(FileManager.default.fileExists(atPath: historyFolder.path) ? "NO, still at \(historyFolder.path)" : "yes")")
    }

    let rootPath = realpath(root.path, nil).map { pointer in defer { free(pointer) }; return String(cString: pointer) } ?? root.path
    let home = rootPath + "/" + FixtureHome.homeName
    let short = { (path: String) in path.hasPrefix(rootPath + "/") ? "<fixture>/" + path.dropFirst(rootPath.count + 1) : path }

    // The fake npm: records how it was called, nothing else.
    let tools = rootPath + "/fake-tools", marker = rootPath + "/npm-was-called.txt"
    do {
        try FileManager.default.createDirectory(atPath: tools, withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho \"args: $*\" > '\(marker)'\necho \"PATH: $PATH\" >> '\(marker)'\necho \"fake npm: cache cleaned\"\n".utf8)
            .write(to: URL(fileURLWithPath: tools + "/npm"))
        chmod(tools + "/npm", 0o755)
    } catch {
        FileHandle.standardError.write(Data("error: cannot write the fake tool: \(error)\n".utf8))
        return 1
    }

    let context = MatchContext(home: URL(fileURLWithPath: home), now: manifest.createdAt, projectRoots: ["~/Desktop"],
                               applicationFolders: ["~/Applications"], systemRoot: rootPath, isAppRegistered: nil)
    let report: MatchReport
    do {
        report = try await RuleMatcher.matchAll(fixtureDemoRules, context: context)
    } catch {
        FileHandle.standardError.write(Data("error: \(error)\n".utf8))
        return 1
    }
    let rules = Dictionary(fixtureDemoRules.rules.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let snapshot = SystemSnapshot()  // synthetic: no processes, no runtimes
    let checker = InUseChecker(snapshot: snapshot, now: manifest.createdAt)
    let selection = report.results.compactMap { result -> SelectedItem? in
        guard let rule = rules[result.ruleId], checker.state(for: result, rule: rule) == .free else { return nil }
        return SelectedItem(result: result, rule: rule)
    }
    let resolver = ToolResolver(searchDirectories: [tools])
    let plan = CleanPlanner.plan(selection, snapshot: snapshot, resolver: resolver, now: manifest.createdAt)

    print("Fixture:  \(rootPath)")
    print("Matches:  \(report.results.count), selected (free): \(selection.count), planned: \(plan.plannedItems.count),"
        + " skipped: \(plan.skipped.count), admin only: \(plan.adminOnly.count)")
    print("Tools:    \(tools) (fake npm only)")
    print("Trash:    <fixture>/Trash")
    print("")

    let executor = CleanExecutor(guard: SafetyGuard(home: URL(fileURLWithPath: home), systemRoot: rootPath),
                                 runner: CommandRunner(resolver: resolver, timeout: .seconds(30)),
                                 fileOps: FixtureTrash(trashFolder: rootPath + "/Trash"), runtimeLister: { SimulatorList() })
    let store = HistoryStore(directory: historyFolder)
    // Real free space of the fixture's volume and the real local snapshot count (tmutil listlocalsnapshots, read-only).
    let session = CleanSession(executor: executor, history: store, volume: URL(fileURLWithPath: rootPath))
    print("History:  \(historyFolder.path)")
    print("Volume:   \(rootPath) (real free space), real snapshot count")
    print("")

    let sizes = { (bytes: Int64) in String(format: "%.1f KB", Double(bytes) / 1_000) }
    var entry: HistoryEntry?
    for await sessionEvent in session.run(plan) {
        let event: CleanEvent
        switch sessionEvent {
        case .clean(let clean): event = clean
        case .failed(let message):
            print("FAILED: \(message)")
            continue
        case .finished(let finished):
            entry = finished
            continue
        }
        switch event {
        case .stepStarted(let index, let step):
            var line = "step \(index + 1) started: stage \(step.stage) \(step.kind.rawValue) \(step.ruleId), \(step.items.count) item(s)"
            if let command = step.command { line += ", command: \(([short(command.executable)] + command.arguments).joined(separator: " "))" }
            print(line)
        case .itemStarted(let item):
            print("  item started:  \(short(item.path))")
        case .itemFinished(let item):
            let outcome: String = switch item.outcome {
            case .trashed(let trashPath): "trashed -> \(short(trashPath))"
            case .deleted: "deleted"
            case .commandSucceeded: "command succeeded"
            case .failed(let message): "FAILED: \(message)"
            case .skipped(let reason): "skipped: \(reason)"
            case .cancelled: "cancelled"
            }
            print("  item finished: \(short(item.item.path))  \(sizes(item.item.allocatedSize))  \(outcome)")
        case .stepFinished(let step):
            var line = "step \(step.stepIndex + 1) finished"
            if let command = step.command {
                line += ": exit \(command.exitCode.map(String.init) ?? "none"), stdout \"\(command.stdoutTail.trimmingCharacters(in: .whitespacesAndNewlines))\""
            }
            print(line)
        case .finished(let run):
            print("clean finished: \(run.steps.count) steps, cancelled \(run.cancelled), skipped before run \(run.skippedBeforeRun.count),"
                + " removed (estimate) \(sizes(run.removedBytesEstimate)), \(String(format: "%.2f", run.finishedAt.timeIntervalSince(run.startedAt))) s")
        }
    }

    guard let entry else {
        print("No history entry was written.")
        return 1
    }
    print("")
    print("History entry (saved, \(store.load().count) in the store):")
    describe(entry, shortenPath: { $0.replacingOccurrences(of: rootPath, with: "<fixture>") }).forEach { print($0) }

    if let candidate = entry.items.first(where: \.canPutBack) {
        print("")
        print("Put back: \(short(candidate.path))")
        do {
            let updated = try store.putBack(itemId: candidate.id, in: entry.id)
            var info = stat()
            print("  back at the original path: \(lstat(candidate.path, &info) == 0 ? "yes" : "NO")")
            print("")
            print("Updated history entry:")
            describe(updated, shortenPath: { $0.replacingOccurrences(of: rootPath, with: "<fixture>") }).forEach { print($0) }
        } catch {
            print("  put back failed: \(error)")
        }
    }
    print("")
    print("Fake npm marker:")
    print(((try? String(contentsOfFile: marker, encoding: .utf8)) ?? "(not written)")
        .split(separator: "\n").map { "  " + $0.replacingOccurrences(of: rootPath, with: "<fixture>") }.joined(separator: "\n"))
    return 0
}
