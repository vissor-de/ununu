// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import Testing
import UnunuFixtures
import UnunuRules
import UnunuSafety
@testable import UnunuActions

// MARK: - Helpers

let day: TimeInterval = 86_400
let now = Date(timeIntervalSince1970: 1_800_000_000)

func realPath(_ path: String) -> String {
    guard let resolved = Darwin.realpath(path, nil) else { return path }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// A temporary system root with fake executables (tiny shell scripts the planner tests never run), removed afterwards.
/// Each tool sits where the command allowlist expects it: `xcrun` in <root>/usr/bin, the others in
/// <root>/opt/homebrew/bin.
func withFakeTools(_ tools: [String], _ body: (ToolResolver) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-tools-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let root = realPath(folder.path)
    let directories = [root + "/opt/homebrew/bin", root + "/usr/bin"]
    for directory in directories + [root + "/home"] {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    }
    for tool in tools {
        let path = (tool == "xcrun" ? directories[1] : directories[0]) + "/" + tool
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: URL(fileURLWithPath: path))
        chmod(path, 0o755)
    }
    try await body(ToolResolver(searchDirectories: directories, home: root + "/home", systemRoot: root))
}

func rule(_ id: String, safety: SafetyLevel = .safe, stage: Int, match: RuleMatch = .path(PathMatch(paths: ["~/x"])),
          preferred: ActionStep? = nil, fallback: ActionStep? = nil, needsAdmin: Bool = false, inUse: InUse = InUse(),
          regenerate: String? = nil) -> Rule {
    Rule(id: id, name: id.replacingOccurrences(of: "-", with: " "), category: .developer, explain: "e", after: "a",
         safety: safety, stage: stage, source: "test", regenerate: regenerate ?? (safety == .rebuildable ? "npm install" : nil),
         needsAdmin: needsAdmin, inUse: inUse, match: match, action: RuleAction(preferred: preferred, fallback: fallback))
}

func item(_ rule: Rule, _ path: String, size: Int64 = 1_000, shared: Int64 = 0, ageDays: Double = 60,
          project: String? = nil, requiresAdmin: Bool = false) -> SelectedItem {
    let date = now.addingTimeInterval(-ageDays * day)
    return SelectedItem(result: RuleMatchResult(
        ruleId: rule.id, path: path, kind: .folder, allocatedSize: size, sharedElsewhereBytes: shared, fileCount: 1,
        newestModification: date, fullyReadable: true, projectPath: project,
        projectNewestModification: project == nil ? nil : date, requiresAdmin: requiresAdmin), rule: rule)
}

let nodeModulesRule = rule("stale-node-modules", safety: .rebuildable, stage: 1,
                           match: .dirname(DirnameMatch(names: ["node_modules"], withinMarker: ["package.json"])),
                           preferred: .delete, inUse: InUse(staleDays: 14))
let npmRule = rule("npm-cache", stage: 2, match: .path(PathMatch(paths: ["~/.npm/_cacache"])),
                   preferred: .command(CommandStep(run: ["npm", "cache", "clean", "--force"])), fallback: .trash,
                   inUse: InUse(processes: ["npm", "node"]))
let chromeRule = rule("chrome-cache", stage: 3, match: .path(PathMatch(paths: ["~/Library/Caches/Google/Chrome/*/Cache"])),
                      fallback: .trash)
let installersRule = rule("old-installers", safety: .review, stage: 4,
                          match: .filetype(FiletypeMatch(folders: ["~/Downloads"], extensions: ["dmg", "pkg"])), fallback: .trash)

let home = "/Users/test"

// MARK: - Planner

@Test func stepsRunInStageOrder() async throws {
    try await withFakeTools(["npm"]) { resolver in
        let selection = [
            item(installersRule, home + "/Downloads/Old-Installer.dmg", size: 2_000),
            item(chromeRule, home + "/Library/Caches/Google/Chrome/Default/Cache", size: 3_000),
            item(npmRule, home + "/.npm/_cacache", size: 4_000),
            item(nodeModulesRule, home + "/Desktop/projects/old-web/node_modules", size: 5_000,
                 project: home + "/Desktop/projects/old-web"),
        ]
        let plan = CleanPlanner.plan(selection, snapshot: SystemSnapshot(), resolver: resolver, now: now)
        #expect(plan.steps.map(\.ruleId) == ["stale-node-modules", "npm-cache", "chrome-cache", "old-installers"])
        #expect(plan.steps.map(\.stage) == [1, 2, 3, 4])
        #expect(plan.steps.map(\.kind) == [.files, .command, .files, .files])
        let npm = try #require(resolver.resolve("npm"))
        #expect(plan.steps.map { $0.items.map(\.method) } == [
            [.delete],
            [.command(tool: "npm", executable: npm, arguments: ["cache", "clean", "--force"])],
            [.trash], [.trash],
        ])
        #expect(plan.skipped.isEmpty && plan.adminOnly.isEmpty)
    }
}

@Test func oneCommandStepPerRule() async throws {
    try await withFakeTools(["npm"]) { resolver in
        let selection = [item(npmRule, home + "/.npm/_cacache", size: 10), item(npmRule, home + "/.npm/_cacache-old", size: 20)]
        let plan = CleanPlanner.plan(selection, snapshot: SystemSnapshot(), resolver: resolver, now: now)
        #expect(plan.steps.count == 1)
        let step = try #require(plan.steps.first)
        #expect(step.kind == .command)
        let npm = try #require(resolver.resolve("npm"))
        #expect(step.command == PlannedCommand(tool: "npm", executable: npm, arguments: ["cache", "clean", "--force"]))
        #expect(step.items.map(\.path) == [home + "/.npm/_cacache-old", home + "/.npm/_cacache"])  // largest first
    }
}

@Test func missingToolFallsBackToTrash() async throws {
    try await withFakeTools(["pnpm"]) { resolver in
        let plan = CleanPlanner.plan([item(npmRule, home + "/.npm/_cacache")], snapshot: SystemSnapshot(), resolver: resolver, now: now)
        #expect(plan.steps.map(\.kind) == [.files])
        #expect(plan.steps.first?.items.first?.method == .trash)
        #expect(plan.steps.first?.command == nil)
    }
}

@Test func commandThatNeedsARunningProcessFallsBack() async throws {
    let dockerRule = rule("docker-data", safety: .review, stage: 4,
                          preferred: .command(CommandStep(run: ["docker", "builder", "prune", "--force"], requiresRunning: ["docker"])),
                          fallback: .trash)
    try await withFakeTools(["docker"]) { resolver in
        let selection = [item(dockerRule, home + "/Library/Containers/com.docker.docker")]
        let notRunning = CleanPlanner.plan(selection, snapshot: SystemSnapshot(processes: [RunningProcess(pid: 10, name: "zsh")]),
                                           resolver: resolver, now: now)
        #expect(notRunning.steps.first?.items.first?.method == .trash)

        let running = CleanPlanner.plan(selection, snapshot: SystemSnapshot(processes: [RunningProcess(pid: 11, name: "docker")]),
                                        resolver: resolver, now: now)
        #expect(running.steps.first?.kind == .command)
    }
}

@Test func itemInUseIsSkippedWithItsReason() async throws {
    try await withFakeTools([]) { resolver in
        let project = home + "/Desktop/projects/old-web"
        let snapshot = SystemSnapshot(processes: [RunningProcess(pid: 4242, name: "node", cwd: project + "/src")])
        let plan = CleanPlanner.plan([item(nodeModulesRule, project + "/node_modules", project: project)],
                                     snapshot: snapshot, resolver: resolver, now: now)
        #expect(plan.steps.isEmpty)
        #expect(plan.skipped.map(\.method) == [.skipped(reason: "node is working in this project")])
    }
}

@Test func neverLevelIsSkipped() async throws {
    try await withFakeTools([]) { resolver in
        let photos = rule("photos-library", safety: .never, stage: 4, fallback: ActionStep.none)
        let plan = CleanPlanner.plan([item(photos, home + "/Pictures/Photos Library.photoslibrary")],
                                     snapshot: SystemSnapshot(), resolver: resolver, now: now)
        #expect(plan.steps.isEmpty)
        #expect(plan.skipped.map(\.method) == [.skipped(reason: "Never removed")])
    }
}

@Test func adminItemsGetTheirExactTerminalCommand() async throws {
    try await withFakeTools([]) { resolver in
        let leftovers = rule("generic-leftovers", safety: .review, stage: 4, fallback: .trash)
        let adminRule = rule("install-data", safety: .review, stage: 4, fallback: .trash, needsAdmin: true)
        let selection = [
            item(leftovers, "/Library/Application Support/Bob's Tool", size: 20, requiresAdmin: true),
            item(adminRule, "/macOS Install Data", size: 10),
        ]
        let plan = CleanPlanner.plan(selection, snapshot: SystemSnapshot(), resolver: resolver, now: now)
        #expect(plan.steps.isEmpty)
        #expect(plan.adminOnly.map(\.method) == [
            .adminOnly(terminalCommand: #"sudo mv '/Library/Application Support/Bob'\''s Tool' "$HOME/.Trash/""#),
            .adminOnly(terminalCommand: #"sudo mv '/macOS Install Data' "$HOME/.Trash/""#),
        ])
        #expect(plan.estimatedBytes == 0)
    }
}

@Test func runtimePlaceholderIsFilledInPerItem() async throws {
    let assets = "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime"
    let runtimeRule = rule("ios-simulator-runtimes", safety: .review, stage: 4,
                           match: .path(PathMatch(paths: [assets + "/*.asset"])),
                           preferred: .command(CommandStep(run: ["xcrun", "simctl", "runtime", "delete", "{runtimeIdentifier}"])),
                           fallback: ActionStep.none, needsAdmin: true)
    func runtime(_ n: Int, _ version: String, _ name: String) -> SimulatorRuntime {
        SimulatorRuntime(identifier: "1A1A1A1A-0000-4000-8000-00000000000\(n)", platform: "iOS", version: version,
                         path: assets + "/\(name).asset",
                         runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-" + version.replacingOccurrences(of: ".", with: "-"))
    }
    let snapshot = SystemSnapshot(runtimes: [runtime(1, "26.2", "old"), runtime(2, "26.5", "mid"), runtime(3, "27.2", "new")],
                                  simulatorDevices: SimulatorDevices())
    try await withFakeTools(["xcrun"]) { resolver in
        let selection = [
            item(runtimeRule, assets + "/old.asset", size: 8),
            item(runtimeRule, assets + "/mid.asset", size: 9),
            item(runtimeRule, "/Users/test/Library/Unmapped/thing", size: 7),
        ]
        let plan = CleanPlanner.plan(selection, snapshot: snapshot, resolver: resolver, now: now)
        let xcrun = try #require(resolver.resolve("xcrun"))
        #expect(plan.steps.map(\.command) == [
            PlannedCommand(tool: "xcrun", executable: xcrun, arguments: ["simctl", "runtime", "delete", "1A1A1A1A-0000-4000-8000-000000000002"]),
            PlannedCommand(tool: "xcrun", executable: xcrun, arguments: ["simctl", "runtime", "delete", "1A1A1A1A-0000-4000-8000-000000000001"]),
        ])
        #expect(plan.steps.allSatisfy { $0.items.count == 1 && $0.kind == .command })
        #expect(plan.adminOnly.isEmpty)  // commands run as the user
        #expect(plan.skipped.map(\.path) == ["/Users/test/Library/Unmapped/thing"])
        #expect(plan.skipped.map(\.method) == [.skipped(reason: "No safe way to remove this right now")])
    }
}

@Test func estimateCountsPlannedItemsOnly() async throws {
    try await withFakeTools([]) { resolver in
        let never = rule("photos-library", safety: .never, stage: 4, fallback: ActionStep.none)
        let admin = rule("install-data", safety: .review, stage: 4, fallback: .trash, needsAdmin: true)
        let selection = [
            item(chromeRule, home + "/a", size: 100, shared: 50),
            item(installersRule, home + "/Downloads/b.dmg", size: 200),
            item(never, home + "/Pictures/c.photoslibrary", size: 1_000),
            item(admin, "/macOS Install Data", size: 5_000),
        ]
        let plan = CleanPlanner.plan(selection, snapshot: SystemSnapshot(), resolver: resolver, now: now)
        #expect(plan.estimatedBytes == 300)
        #expect(plan.createdAt == now)
    }
}

// MARK: - Dry run

/// Size and modification date of everything in the tree, without following symlinks.
private func treeSnapshot(_ root: String) -> [String: [Double]] {
    var entries: [String: [Double]] = [:]
    let enumerator = FileManager.default.enumerator(atPath: root)
    while let relative = enumerator?.nextObject() as? String {
        var info = stat()
        guard lstat(root + "/" + relative, &info) == 0 else { continue }
        entries[relative] = [Double(info.st_size), Double(info.st_mtimespec.tv_sec), Double(info.st_mtimespec.tv_nsec),
                             Double(info.st_mode)]
    }
    return entries
}

@Test func dryRunChangesNothingAndDecidesEveryItem() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-actions-\(UUID().uuidString)")
    let manifest = try FixtureHome.build(at: root)
    defer { try? FixtureHome.remove(at: root) }
    let rootPath = realPath(root.path)
    let fixtureHome = rootPath + "/" + FixtureHome.homeName
    let created = manifest.createdAt

    func fixtureItem(_ rule: Rule, _ relative: String, ageDays: Double, project: String? = nil) -> SelectedItem {
        let date = created.addingTimeInterval(-ageDays * day)
        return SelectedItem(result: RuleMatchResult(
            ruleId: rule.id, path: fixtureHome + "/" + relative, kind: .folder, allocatedSize: 1_000, fileCount: 1,
            newestModification: date, fullyReadable: true, projectPath: project.map { fixtureHome + "/" + $0 },
            projectNewestModification: project == nil ? nil : date), rule: rule)
    }
    let documentsRule = rule("forced-documents", safety: .review, stage: 4,
                             match: .filetype(FiletypeMatch(folders: ["~/Documents"], extensions: [])), fallback: .trash)
    let selection = [
        fixtureItem(nodeModulesRule, "Desktop/projects/old-web/node_modules", ageDays: 60, project: "Desktop/projects/old-web"),
        fixtureItem(npmRule, ".npm/_cacache", ageDays: 20),
        fixtureItem(installersRule, "Downloads/Old-Installer.dmg", ageDays: 45),
        fixtureItem(documentsRule, "Documents/Report.pages", ageDays: 30),
    ]

    try await withFakeTools(["npm"]) { resolver in
        let before = treeSnapshot(rootPath)
        let plan = CleanPlanner.plan(selection, snapshot: SystemSnapshot(), resolver: resolver, now: created)
        #expect(plan.plannedItems.count == 4)
        let safetyGuard = SafetyGuard(home: URL(fileURLWithPath: fixtureHome), systemRoot: rootPath)
        let report = await CleanPlanner.dryRun(plan, guard: safetyGuard)
        #expect(treeSnapshot(rootPath) == before)
        #expect(!before.isEmpty)

        #expect(report.items.count == 4)
        let decisions = Dictionary(uniqueKeysWithValues: report.items.map { ($0.item.ruleId, $0.decision) })
        #expect(decisions["stale-node-modules"] == .allowed)
        #expect(decisions["npm-cache"] == .allowed)
        #expect(decisions["old-installers"] == .allowed)
        #expect(decisions["forced-documents"] == .denied(.personalFolder))
        #expect(report.wouldSkipNow == 1)
        #expect(report.wouldRemoveBytes == 3_000)
    }
}

// MARK: - Tool resolver

@Test func resolverFindsOnlyExecutables() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-resolver-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let first = base.appendingPathComponent("first").path, second = base.appendingPathComponent("second").path
    for folder in [first, second] { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
    let script = Data("#!/bin/sh\nexit 0\n".utf8)
    try script.write(to: URL(fileURLWithPath: first + "/mytool"))
    chmod(first + "/mytool", 0o644)  // same name, not executable: ignored
    try script.write(to: URL(fileURLWithPath: second + "/mytool"))
    chmod(second + "/mytool", 0o755)
    try FileManager.default.createSymbolicLink(atPath: first + "/linked", withDestinationPath: second + "/mytool")

    let resolver = ToolResolver(searchDirectories: [realPath(first), realPath(second), base.path + "/missing"])
    #expect(resolver.searchDirectories == [realPath(first), realPath(second)])
    #expect(resolver.resolve("mytool") == realPath(second) + "/mytool")
    #expect(resolver.resolve("linked") == realPath(first) + "/linked")
    #expect(resolver.resolve("a/b") == nil)
    #expect(resolver.resolve("missing-tool") == nil)
    #expect(resolver.pathEnvironment == realPath(first) + ":" + realPath(second))
}

/// A rule built without the loader (or a library that slipped through) is checked again at plan time.
@Test func commandOutsideTheAllowlistIsNeverPlanned() async throws {
    let wide = rule("npm-wide", stage: 2, match: .path(PathMatch(paths: ["~/.npm/_cacache"])),
                    preferred: .command(CommandStep(run: ["npm", "cache", "clean", "--force", "--global"])), fallback: .trash)
    let prune = rule("docker-all", safety: .review, stage: 4,
                     preferred: .command(CommandStep(run: ["docker", "system", "prune", "--force"])), fallback: ActionStep.none)
    try await withFakeTools(["npm", "docker"]) { resolver in
        let plan = CleanPlanner.plan([item(wide, home + "/.npm/_cacache"), item(prune, home + "/Library/Containers/com.docker.docker")],
                                     snapshot: SystemSnapshot(), resolver: resolver, now: now)
        #expect(!plan.steps.contains { $0.kind == .command })
        #expect(plan.steps.flatMap(\.items).map(\.method) == [.trash])
        #expect(plan.skipped.map(\.path) == [home + "/Library/Containers/com.docker.docker"])
    }
}

@Test func runtimeIdentifierOutsideItsPatternIsNeverPlanned() async throws {
    let assets = "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime"
    let runtimeRule = rule("ios-simulator-runtimes", safety: .review, stage: 4,
                           match: .path(PathMatch(paths: [assets + "/*.asset"])),
                           preferred: .command(CommandStep(run: ["xcrun", "simctl", "runtime", "delete", "{runtimeIdentifier}"])),
                           fallback: ActionStep.none, needsAdmin: true)
    let snapshot = SystemSnapshot(runtimes: [
        SimulatorRuntime(identifier: "--all", platform: "iOS", version: "26.2", path: assets + "/old.asset"),
        SimulatorRuntime(identifier: "1A1A1A1A-0000-4000-8000-000000000003", platform: "iOS", version: "27.2", path: assets + "/new.asset"),
    ])
    try await withFakeTools(["xcrun"]) { resolver in
        let plan = CleanPlanner.plan([item(runtimeRule, assets + "/old.asset")], snapshot: snapshot, resolver: resolver, now: now)
        #expect(plan.steps.isEmpty)
        #expect(plan.skipped.map(\.path) == [assets + "/old.asset"])
    }
}
