// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CryptoKit
import Darwin
import Foundation
import Testing
import UnunuFixtures
import UnunuRules
import UnunuSafety
@testable import UnunuActions

// Every clean here runs inside its own fixture, with FixtureTrash and fake tools written into the fixture. No test
// uses the real Trash.

extension Tag {
    /// Uses real system tools (sleep, echo, git) or this Mac's real state (the process list, the real Trash).
    @Tag static var system: Self
}

extension Trait where Self == ConditionTrait {
    /// Goes with every `.tags(.system)`. `swift test` cannot filter by tag, so the tag marks the test and this leaves it
    /// out when UNUNU_SKIP_SYSTEM_TESTS=1, as CI sets it (CONTRIBUTING.md "Tests"). Without the variable it runs.
    static var unlessSystemSkipped: Self {
        .disabled(if: ProcessInfo.processInfo.environment["UNUNU_SKIP_SYSTEM_TESTS"] == "1",
                  "a .system test, and UNUNU_SKIP_SYSTEM_TESTS=1")
    }
}

// MARK: - Fixture

/// The fixture's rules. No `inUse.processes`: the final checks read this Mac's real process list.
let executorRules = RuleLibrary(version: "1.0.0", rules: [
    rule("stale-node-modules", safety: .rebuildable, stage: 1,
         match: .dirname(DirnameMatch(names: ["node_modules"], withinMarker: ["package.json"])), preferred: .delete,
         inUse: InUse(staleDays: 14)),
    rule("stale-next-build", safety: .rebuildable, stage: 1,
         match: .dirname(DirnameMatch(names: [".next"], withinMarker: ["package.json"])), preferred: .delete,
         inUse: InUse(staleDays: 14)),
    rule("stale-rust-target", safety: .rebuildable, stage: 1,
         match: .dirname(DirnameMatch(names: ["target"], withinMarker: ["Cargo.toml"])), preferred: .delete,
         inUse: InUse(staleDays: 14)),
    rule("npm-cache", stage: 2, match: .path(PathMatch(paths: ["~/.npm/_cacache"])),
         preferred: .command(CommandStep(run: ["npm", "cache", "clean", "--force"])), fallback: .trash),
    rule("chrome-cache", stage: 3, match: .path(PathMatch(paths: ["~/Library/Caches/Google/Chrome/*/Cache"])), fallback: .trash),
    rule("old-installers", safety: .review, stage: 4,
         match: .filetype(FiletypeMatch(folders: ["~/Downloads"], extensions: ["dmg", "pkg"], olderThanDays: 30)),
         fallback: .trash),
])

struct ExecFixture {
    let root: URL
    let rootPath: String
    let home: String
    let created: Date
    let tools: String
    let marker: String
    var trash: String { rootPath + "/Trash" }
    var resolver: ToolResolver { ToolResolver(searchDirectories: [tools], home: home, systemRoot: rootPath) }

    func path(_ relative: String) -> String { home + "/" + relative }

    func writeNpm(_ body: String) throws {
        let script = tools + "/npm"
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: URL(fileURLWithPath: script))
        chmod(script, 0o755)
    }

    /// Matches the rules against the fixture, selects every free item and plans it, with a synthetic snapshot.
    func plan(only ruleIds: Set<String>? = nil) async throws -> CleanPlan {
        let context = MatchContext(home: URL(fileURLWithPath: home), now: created, projectRoots: ["~/Desktop"],
                                   applicationFolders: ["~/Applications"], systemRoot: rootPath, isAppRegistered: nil)
        let report = try await RuleMatcher.matchAll(executorRules, context: context)
        let rules = Dictionary(uniqueKeysWithValues: executorRules.rules.map { ($0.id, $0) })
        let checker = InUseChecker(snapshot: SystemSnapshot(), now: created)
        let selection = report.results.compactMap { result -> SelectedItem? in
            guard ruleIds?.contains(result.ruleId) ?? true, let rule = rules[result.ruleId],
                  checker.state(for: result, rule: rule) == .free else { return nil }
            return SelectedItem(result: result, rule: rule)
        }
        return CleanPlanner.plan(selection, snapshot: SystemSnapshot(), resolver: resolver, now: created)
    }

    func executor(_ fileOps: (any FileOperations)? = nil) -> CleanExecutor {
        CleanExecutor(guard: SafetyGuard(home: URL(fileURLWithPath: home), systemRoot: rootPath),
                      runner: CommandRunner(resolver: resolver, timeout: .seconds(30)),
                      fileOps: fileOps ?? FixtureTrash(trashFolder: trash), runtimeLister: { SimulatorList() })
    }
}

func withExecFixture(_ body: (ExecFixture) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-exec-\(UUID().uuidString)")
    let manifest = try FixtureHome.build(at: root)
    defer { try? FixtureHome.remove(at: root) }
    let rootPath = realPath(root.path)
    let fx = ExecFixture(root: root, rootPath: rootPath, home: rootPath + "/" + FixtureHome.homeName,
                         created: manifest.createdAt, tools: rootPath + "/opt/homebrew/bin", marker: rootPath + "/npm-marker.txt")
    try FileManager.default.createDirectory(atPath: fx.tools, withIntermediateDirectories: true)
    try fx.writeNpm("echo \"args: $*\" > '\(fx.marker)'\necho \"PATH: $PATH\" >> '\(fx.marker)'")
    try await body(fx)
}

func collect(_ stream: AsyncStream<CleanEvent>) async -> [CleanEvent] {
    var events: [CleanEvent] = []
    for await event in stream { events.append(event) }
    return events
}

func finalReport(_ events: [CleanEvent]) throws -> CleanRunReport {
    guard case .finished(let report)? = events.last else { throw ExecTestError.noFinishedEvent }
    return report
}

enum ExecTestError: Error { case noFinishedEvent }

extension CleanRunReport {
    var allItems: [ItemReport] { steps.flatMap(\.items) }
    func outcome(_ path: String) -> ItemOutcome? { allItems.first { $0.item.path == path }?.outcome }
}

func exists(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0
}

/// Size and modification date of everything at and below `path`, without following symlinks.
func tree(_ path: String) -> [String: [Int64]] {
    var entries: [String: [Int64]] = [:]
    func add(_ full: String, _ key: String) {
        var info = stat()
        guard lstat(full, &info) == 0 else { return }
        entries[key] = [Int64(info.st_size), Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec)]
    }
    add(path, ".")
    let enumerator = FileManager.default.enumerator(atPath: path)
    while let relative = enumerator?.nextObject() as? String { add(path + "/" + relative, relative) }
    return entries
}

/// Every path below `root` whose name starts with `prefix`.
func entries(under root: String, named prefix: String) -> [String] {
    var found: [String] = []
    let enumerator = FileManager.default.enumerator(atPath: root)
    while let relative = enumerator?.nextObject() as? String {
        if (relative as NSString).lastPathComponent.hasPrefix(prefix) { found.append(relative) }
    }
    return found
}

// MARK: - Tests

@Test func fullRunCleansThePlanInOrder() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan()
        let events = await collect(fx.executor().run(plan))
        let report = try finalReport(events)

        #expect(!exists(fx.path("Desktop/projects/old-web/node_modules")))
        #expect(!exists(fx.path("Desktop/projects/old-web/.next")))
        #expect(report.outcome(fx.path("Desktop/projects/old-web/node_modules")) == .deleted)
        #expect(report.outcome(fx.path("Library/Caches/Google/Chrome/Default/Cache")) == .trashed(trashPath: fx.trash + "/Cache"))
        #expect(report.outcome(fx.path("Downloads/Old-Installer.dmg")) == .trashed(trashPath: fx.trash + "/Old-Installer.dmg"))
        #expect(exists(fx.trash + "/Cache") && exists(fx.trash + "/Old-Installer.dmg"))
        #expect(!exists(fx.path("Library/Caches/Google/Chrome/Default/Cache")))
        #expect(report.outcome(fx.path(".npm/_cacache")) == .commandSucceeded)
        #expect(try String(contentsOfFile: fx.marker, encoding: .utf8) == "args: cache clean --force\nPATH: \(fx.tools)\n")
        #expect(report.steps.compactMap(\.command?.exitCode) == [0])

        // Events in plan order, finished last.
        let finished = events.compactMap { event -> String? in if case .itemFinished(let r) = event { r.item.path } else { nil } }
        #expect(finished == plan.plannedItems.map(\.path))
        let started = events.compactMap { event -> Int? in if case .stepStarted(let i, _) = event { i } else { nil } }
        #expect(started == Array(plan.steps.indices))
        if case .finished = events.last {} else { Issue.record("finished is not last") }
        #expect(events.filter { if case .finished = $0 { true } else { false } }.count == 1)
        #expect(!report.cancelled)
        #expect(report.removedBytesEstimate == plan.estimatedBytes)
        #expect(report.allItems.allSatisfy { if case .failed = $0.outcome { false } else if case .skipped = $0.outcome { false } else { true } })
    }
}

@Test func everythingOutsideThePlanIsUntouched() async throws {
    try await withExecFixture { fx in
        let kept = ["Documents", "Pictures", "Desktop/projects/old-web/src/index.js", "Library/pnpm/store",
                    "Desktop/projects/fresh-web", "Desktop/projects/old-web/package.json"]
        let before = kept.map { tree(fx.path($0)) }
        let plan = try await fx.plan()
        #expect(plan.plannedItems.count >= 8)
        _ = await collect(fx.executor().run(plan))
        for (index, path) in kept.enumerated() {
            #expect(!before[index].isEmpty, "\(path)")
            #expect(tree(fx.path(path)) == before[index], "\(path) changed")
        }
    }
}

@Test func itemChangedSincePlanningIsSkipped() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan(only: ["stale-node-modules"])
        try FileManager.default.setAttributes([.modificationDate: Date()],
                                              ofItemAtPath: fx.path("Desktop/projects/old-web/package.json"))
        let report = try finalReport(await collect(fx.executor().run(plan)))
        #expect(report.outcome(fx.path("Desktop/projects/old-web/node_modules")) == .skipped("Changed today"))
        #expect(exists(fx.path("Desktop/projects/old-web/node_modules")))
        #expect(report.outcome(fx.path("Desktop/projects/pnpm-app/node_modules")) == .deleted)  // other project unaffected
    }
}

/// Polls the live process list until `pid` shows up under `name` (after exec) with a working folder. A freshly
/// spawned child can briefly still carry the parent's name. The deadline is only there so a broken run cannot hang.
func waitUntilListed(pid: Int32, name: String) async -> Bool {
    let deadline = Date().addingTimeInterval(10)
    while Date() < deadline {
        if SystemSnapshotter.processes().contains(where: { $0.pid == pid && $0.name == name && $0.cwd != nil }) { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return false
}

@Test(.tags(.system), .unlessSystemSkipped) func processThatAppearsBlocksItsProject() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan(only: ["stale-rust-target", "stale-node-modules"])
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        sleeper.currentDirectoryURL = URL(fileURLWithPath: fx.path("Desktop/projects/rusty"))
        try sleeper.run()
        defer {
            sleeper.terminate()  // the test's own child
            sleeper.waitUntilExit()
        }
        try #require(await waitUntilListed(pid: sleeper.processIdentifier, name: "sleep"))

        let report = try finalReport(await collect(fx.executor().run(plan)))
        #expect(report.outcome(fx.path("Desktop/projects/rusty/target")) == .skipped("sleep is working in this project"))
        #expect(exists(fx.path("Desktop/projects/rusty/target")))
        #expect(report.outcome(fx.path("Desktop/projects/old-web/node_modules")) == .deleted)
    }
}

@Test func symlinkSwappedInIsSkipped() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan(only: ["stale-next-build"])
        let next = fx.path("Desktop/projects/old-web/.next")
        let documents = tree(fx.path("Documents"))
        try FileManager.default.removeItem(atPath: next)
        try FileManager.default.createSymbolicLink(atPath: next, withDestinationPath: fx.path("Documents"))

        let report = try finalReport(await collect(fx.executor().run(plan)))
        #expect(report.outcome(next) == .skipped(DenyReason.symlink.plainText))
        #expect(tree(fx.path("Documents")) == documents)
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: next)) == fx.path("Documents"))
    }
}

@Test func itemGoneSincePlanningIsSkipped() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan(only: ["stale-rust-target"])
        try FileManager.default.removeItem(atPath: fx.path("Desktop/projects/rusty/target"))
        let report = try finalReport(await collect(fx.executor().run(plan)))
        #expect(report.outcome(fx.path("Desktop/projects/rusty/target")) == .skipped(DenyReason.missing.plainText))
    }
}

@Test func cancellingStopsBetweenItems() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan()
        let later = plan.plannedItems.dropFirst().map(\.path)
        #expect(later.count >= 7)
        // The cancel arrives right after the first item is removed, before the executor looks at the next one.
        // Cancelling from the event loop instead races the executor: events are delivered asynchronously, so the
        // next item may already be past its last cancel check when the consumer sees the first itemFinished.
        let cancellation = CleanCancellation()
        let fileOps = CancelAfterFirst(base: FixtureTrash(trashFolder: fx.trash), cancellation: cancellation)
        var events: [CleanEvent] = []
        for await event in fx.executor(fileOps).run(plan, cancellation: cancellation) {
            events.append(event)
        }
        let report = try finalReport(events)
        #expect(report.cancelled)
        let items = report.allItems
        #expect(items.first?.item.path == plan.plannedItems.first?.path)
        #expect(items.first?.outcome == .deleted)
        #expect(!exists(plan.plannedItems[0].path))
        #expect(items.dropFirst().allSatisfy { $0.outcome == .cancelled })
        #expect(later.allSatisfy(exists))
        #expect(!exists(fx.marker))  // the command never ran
        #expect(entries(under: fx.rootPath, named: LiveFileOperations.deletingPrefix).isEmpty)
    }
}

@Test func failingCommandDoesNotStopTheRun() async throws {
    try await withExecFixture { fx in
        try fx.writeNpm("echo boom >&2\nexit 2")
        let plan = try await fx.plan(only: ["npm-cache", "chrome-cache", "old-installers"])
        let report = try finalReport(await collect(fx.executor().run(plan)))
        guard case .failed(let message)? = report.outcome(fx.path(".npm/_cacache")) else {
            Issue.record("npm item did not fail")
            return
        }
        #expect(message.contains("Exit code 2") && message.contains("boom"), "\(message)")
        #expect(report.steps.first?.command?.exitCode == 2)
        #expect(report.outcome(fx.path("Library/Caches/Google/Chrome/Default/Cache")) == .trashed(trashPath: fx.trash + "/Cache"))
        #expect(report.outcome(fx.path("Downloads/Old-Installer.dmg")) == .trashed(trashPath: fx.trash + "/Old-Installer.dmg"))
    }
}

/// Renames like the real delete, then fails to remove.
struct FailingAfterRename: FileOperations {
    let trash: FixtureTrash
    func moveToTrash(_ path: String) throws -> String { try trash.moveToTrash(path) }
    func deleteRecursively(_ path: String) throws {
        try LiveFileOperations().deleteRecursively(path, remove: { _, _ in EIO })
    }
}

@Test func failedDeleteReportsTheRenamedPath() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan(only: ["stale-rust-target"])
        let report = try finalReport(await collect(fx.executor(FailingAfterRename(trash: FixtureTrash(trashFolder: fx.trash))).run(plan)))
        guard case .failed(let message)? = report.outcome(fx.path("Desktop/projects/rusty/target")) else {
            Issue.record("delete did not fail")
            return
        }
        let renamed = entries(under: fx.path("Desktop/projects/rusty"), named: LiveFileOperations.deletingPrefix)
        #expect(renamed.count == 1)
        let renamedPath = fx.path("Desktop/projects/rusty/") + (renamed.first ?? "?")
        #expect(message.contains(renamedPath), "\(message)")
        #expect(exists(renamedPath))
    }
}

@Test func skippedAndAdminItemsAreNeverTouched() async throws {
    try await withExecFixture { fx in
        let never = rule("photos", safety: .never, stage: 4, fallback: ActionStep.none)
        let admin = rule("admin-leftover", safety: .review, stage: 4, fallback: .trash)
        let chrome = executorRules.rules.first { $0.id == "chrome-cache" }!
        let photo = fx.path("Pictures/photo.jpg"), report = fx.path("Documents/Report.pages")
        let selection = [
            item(never, photo, ageDays: 30),
            item(admin, report, ageDays: 30, requiresAdmin: true),
            item(chrome, fx.path("Library/Caches/Google/Chrome/Default/Cache"), ageDays: 30),
        ]
        let plan = CleanPlanner.plan(selection, snapshot: SystemSnapshot(), resolver: fx.resolver, now: fx.created)
        #expect(plan.skipped.count == 1 && plan.adminOnly.count == 1)
        let before = [tree(photo), tree(report)]
        let run = try finalReport(await collect(fx.executor().run(plan)))
        #expect(run.skippedBeforeRun.map(\.item.path) == [photo, report])
        #expect(run.skippedBeforeRun.allSatisfy { if case .skipped = $0.outcome { true } else { false } })
        #expect([tree(photo), tree(report)] == before)
        #expect(run.allItems.map(\.item.path) == [fx.path("Library/Caches/Google/Chrome/Default/Cache")])
    }
}

@Test func deletingHardLinksLeavesTheStoreIntact() async throws {
    try await withExecFixture { fx in
        let store = fx.path("Library/pnpm/store/v10/files")
        func hashes() throws -> [String: String] {
            var result: [String: String] = [:]
            let enumerator = FileManager.default.enumerator(atPath: store)
            while let relative = enumerator?.nextObject() as? String {
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: store + "/" + relative, isDirectory: &isDirectory),
                      !isDirectory.boolValue else { continue }
                let data = try Data(contentsOf: URL(fileURLWithPath: store + "/" + relative))
                result[relative] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            }
            return result
        }
        let before = try hashes()
        #expect(before.count == 30)
        let plan = try await fx.plan(only: ["stale-node-modules"])
        let report = try finalReport(await collect(fx.executor().run(plan)))
        #expect(report.outcome(fx.path("Desktop/projects/pnpm-app/node_modules")) == .deleted)
        #expect(!exists(fx.path("Desktop/projects/pnpm-app/node_modules")))
        #expect(try hashes() == before)
    }
}

@Test func deleteRefusesASymlink() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-symlink-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("target"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let base = realPath(folder.path)
    try Data("keep".utf8).write(to: URL(fileURLWithPath: base + "/target/file.txt"))
    try FileManager.default.createSymbolicLink(atPath: base + "/link", withDestinationPath: base + "/target")
    let before = tree(base + "/target")

    #expect(throws: FileOperationError.symlink(base + "/link")) { try LiveFileOperations().deleteRecursively(base + "/link") }
    #expect(tree(base + "/target") == before)
    #expect(exists(base + "/link"))
    #expect(entries(under: base, named: LiveFileOperations.deletingPrefix).isEmpty)
}

/// Passes file operations through and cancels the run once the first one has finished.
private struct CancelAfterFirst: FileOperations {
    let base: any FileOperations
    let cancellation: CleanCancellation

    func moveToTrash(_ path: String) throws -> String {
        defer { cancellation.cancel() }
        return try base.moveToTrash(path)
    }

    func deleteRecursively(_ path: String) throws {
        defer { cancellation.cancel() }
        try base.deleteRecursively(path)
    }
}

// MARK: - Untrusted tools and symlinks

/// Right before a command runs, the tool must resolve inside a folder that command may be installed in.
@Test func commandFromAnUntrustedFolderNeverRuns() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan(only: ["npm-cache"])
        #expect(plan.steps.first?.kind == .command)
        // Same tool name, now only in a folder no allowlist entry names.
        let stray = fx.rootPath + "/Downloads-tools"
        try FileManager.default.createDirectory(atPath: stray, withIntermediateDirectories: true)
        try FileManager.default.moveItem(atPath: fx.tools + "/npm", toPath: stray + "/npm")
        let executor = CleanExecutor(guard: SafetyGuard(home: URL(fileURLWithPath: fx.home), systemRoot: fx.rootPath),
                                     runner: CommandRunner(resolver: ToolResolver(searchDirectories: [stray], home: fx.home,
                                                                                  systemRoot: fx.rootPath), timeout: .seconds(30)),
                                     fileOps: FixtureTrash(trashFolder: fx.trash), runtimeLister: { SimulatorList() })
        let report = try finalReport(await collect(executor.run(plan)))
        #expect(report.outcome(fx.path(".npm/_cacache")) == .skipped(DenyReason.commandNotAllowed.plainText))
        #expect(!exists(fx.marker))
        #expect(exists(fx.path(".npm/_cacache")))
    }
}

/// No folder on the way may be a symlink, so a folder swapped for a symlink after the final check cannot
/// redirect a delete or a move to the Trash.
@Test func deleteAndTrashRefuseASymlinkOnTheWay() throws {
    let folder = realPath(FileManager.default.temporaryDirectory.path) + "/ununu-symlink-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: folder) }
    try FileManager.default.createDirectory(atPath: folder + "/real/target", withIntermediateDirectories: true)
    try Data(count: 16).write(to: URL(fileURLWithPath: folder + "/real/target/a.bin"))
    try FileManager.default.createSymbolicLink(atPath: folder + "/link", withDestinationPath: folder + "/real")

    #expect(throws: FileOperationError.symlink(folder + "/link/target")) {
        try LiveFileOperations().deleteRecursively(folder + "/link/target")
    }
    #expect(throws: FileOperationError.symlink(folder + "/link/target")) {
        _ = try LiveFileOperations().moveToTrash(folder + "/link/target")
    }
    #expect(throws: FileOperationError.symlink(folder + "/link")) { try LiveFileOperations().deleteRecursively(folder + "/link") }
    #expect(FileManager.default.fileExists(atPath: folder + "/real/target/a.bin"))

    // The real path is removed, and nothing is left under a hidden name.
    try LiveFileOperations().deleteRecursively(folder + "/real/target")
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder + "/real") == [])
}

// MARK: - Stop after this step

/// Passes file operations through and asks the run to stop after its current step once an operation on one of
/// `trigger` has finished (all of them when `trigger` is nil).
private struct StopAfterFirst: FileOperations {
    let base: any FileOperations
    let cancellation: CleanCancellation
    var trigger: Set<String>? = nil

    func moveToTrash(_ path: String) throws -> String {
        defer { if trigger?.contains(path) ?? true { cancellation.stopAfterCurrentStep() } }
        return try base.moveToTrash(path)
    }

    func deleteRecursively(_ path: String) throws {
        defer { if trigger?.contains(path) ?? true { cancellation.stopAfterCurrentStep() } }
        try base.deleteRecursively(path)
    }
}

/// Stop during a step with several items: every item of that step is still removed, and no later step starts.
@Test func stopDuringAMultiItemStepFinishesThatStep() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan()
        let index = try #require(plan.steps.firstIndex { $0.kind == .files && $0.items.count >= 2 },
                                 "the plan must hold a file step with several items")
        #expect(index < plan.steps.count - 1, "and a step after it")
        let step = plan.steps[index]
        let cancellation = CleanCancellation()
        let fileOps = StopAfterFirst(base: FixtureTrash(trashFolder: fx.trash), cancellation: cancellation,
                                     trigger: Set(step.items.map(\.path)))
        let report = try finalReport(await collect(fx.executor(fileOps).run(plan, cancellation: cancellation)))

        #expect(report.cancelled)
        // That step ran to its end: every item removed, though Stop came after the first one.
        let stopped = report.steps[index]
        #expect(stopped.items.count == step.items.count)
        #expect(stopped.items.allSatisfy { $0.outcome == .deleted || $0.outcome.isTrashed })
        #expect(step.items.allSatisfy { !exists($0.path) })
        // Nothing after it started.
        let later = report.steps.dropFirst(index + 1).flatMap(\.items)
        #expect(!later.isEmpty)
        #expect(later.allSatisfy { $0.outcome == .cancelled })
        #expect(plan.steps.dropFirst(index + 1).flatMap(\.items).allSatisfy { exists($0.path) })
    }
}

/// Stop while a command runs: the command is never terminated and runs until it exits by itself; nothing after it
/// starts.
@Test func stopDuringACommandStepLetsTheCommandFinish() async throws {
    try await withExecFixture { fx in
        // The command waits until the test has pressed Stop (it creates the go file right after), then leaves its
        // marker: the marker can only be there if the command ran to its end. The loop limit is only there so a broken
        // run cannot hang; the fixture's PATH has no system tools, so sleep is called by its full path.
        let go = fx.rootPath + "/go"
        try fx.writeNpm("""
            i=0
            while [ ! -e '\(go)' ] && [ "$i" -lt 1200 ]; do /bin/sleep 0.05; i=$((i + 1)); done
            echo finished > '\(fx.marker)'
            """)
        let plan = try await fx.plan(only: ["npm-cache", "old-installers"])
        #expect(plan.steps.map(\.kind) == [.command, .files])
        let installers = try #require(plan.steps.last).items.map(\.path)
        let cancellation = CleanCancellation()
        var events: [CleanEvent] = []
        for await event in fx.executor().run(plan, cancellation: cancellation) {
            if case .itemStarted(let item) = event, case .command = item.method {
                cancellation.stopAfterCurrentStep()
                FileManager.default.createFile(atPath: go, contents: nil)
            }
            events.append(event)
        }
        let report = try finalReport(events)
        #expect(report.cancelled)
        #expect(report.steps[0].items.allSatisfy { $0.outcome == .commandSucceeded })
        #expect(try String(contentsOfFile: fx.marker, encoding: .utf8) == "finished\n")
        #expect(report.steps[1].items.allSatisfy { $0.outcome == .cancelled })
        #expect(installers.allSatisfy(exists))
        #expect(!events.contains { if case .itemStarted(let item) = $0 { installers.contains(item.path) } else { false } })
    }
}

/// Stop after the last step has started changes nothing: the run ends normally.
@Test func stopDuringTheLastStepIsNotAStoppedRun() async throws {
    try await withExecFixture { fx in
        let plan = try await fx.plan(only: ["chrome-cache"])
        #expect(plan.steps.count == 1)
        let cancellation = CleanCancellation()
        let fileOps = StopAfterFirst(base: FixtureTrash(trashFolder: fx.trash), cancellation: cancellation)
        let report = try finalReport(await collect(fx.executor(fileOps).run(plan, cancellation: cancellation)))
        #expect(!report.cancelled)
        #expect(report.allItems.allSatisfy { $0.outcome.isTrashed })
    }
}

extension ItemOutcome {
    var isTrashed: Bool { if case .trashed = self { true } else { false } }
}
