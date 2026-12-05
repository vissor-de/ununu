// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuRules
@testable import UnunuSafety

// In-use checks and the final pre-removal check. Fixture helpers are in SafetyGuardTests.swift.

private func rule(_ id: String, _ match: RuleMatch, safety: SafetyLevel = .rebuildable, staleDays: Int = 0,
                  processes: [String] = [], bundleIds: [String] = []) -> Rule {
    Rule(id: id, name: id, category: .developer, explain: "e", after: "a", safety: safety, stage: 1, source: "s",
         regenerate: safety == .rebuildable ? "r" : nil,
         inUse: InUse(processes: processes, bundleIds: bundleIds, staleDays: staleDays),
         match: match, action: RuleAction(preferred: safety == .rebuildable ? .delete : .trash))
}

private let nodeModules = rule("stale-node-modules", .dirname(DirnameMatch(names: ["node_modules"], withinMarker: ["package.json"])),
                               staleDays: 14)
private let rustTarget = rule("stale-rust-target", .dirname(DirnameMatch(names: ["target"], withinMarker: ["Cargo.toml"])),
                              staleDays: 14)

private extension Fixture {
    var matchContext: MatchContext {
        MatchContext(home: URL(fileURLWithPath: home), now: now, applicationFolders: ["~/Applications"],
                     systemRoot: rootPath, isAppRegistered: nil)
    }

    func results(_ rule: Rule) async throws -> [String: RuleMatchResult] {
        let found = try await RuleMatcher.match(rule, context: matchContext)
        return Dictionary(found.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

private func plainResult(_ path: String) -> RuleMatchResult {
    RuleMatchResult(ruleId: "r", path: path, kind: .folder, allocatedSize: 1, fileCount: 1,
                    newestModification: Date(timeIntervalSince1970: 0), fullyReadable: true)
}

private func resourceData(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Resources"))
    return try Data(contentsOf: url)
}

// MARK: - Checker

@Test func processWorkingInProjectBlocksOnlyThatProject() async throws {
    try await withFixture { fx in
        let found = try await fx.results(nodeModules)
        let oldWeb = try #require(found[fx.path("Desktop/projects/old-web/node_modules")])
        let freshWeb = try #require(found[fx.path("Desktop/projects/fresh-web/node_modules")])
        #expect(oldWeb.isStale(staleDays: 14, now: fx.now))

        let node = RunningProcess(pid: 4242, name: "node", cwd: fx.path("Desktop/projects/old-web/src"))
        let checker = InUseChecker(snapshot: SystemSnapshot(processes: [node]), now: fx.now)
        #expect(checker.state(for: oldWeb, rule: nodeModules) == .inUse([.workingInProject(processName: "node", pid: 4242)]))
        #expect(checker.state(for: freshWeb, rule: nodeModules) == .inUse([.recentlyChanged(days: 2)]))
    }
}

@Test func processElsewhereBlocksNothing() async throws {
    try await withFixture { fx in
        let shell = RunningProcess(pid: 7, name: "zsh", cwd: fx.path("Downloads"))
        let checker = InUseChecker(snapshot: SystemSnapshot(processes: [shell]), now: fx.now)
        for result in try await fx.results(nodeModules).values {
            guard case .inUse(let reasons) = checker.state(for: result, rule: nodeModules) else { continue }
            #expect(!reasons.contains { if case .workingInProject = $0 { true } else { false } }, "\(result.path)")
        }
    }
}

@Test func namedProcessesAndApps() {
    let cache = plainResult("/Users/someone/Library/Caches/Google/Chrome/Default/Cache")
    let byName = rule("chrome", .path(PathMatch(paths: ["~/x"])), safety: .safe, processes: ["Google Chrome"])
    let chrome = RunningProcess(pid: 10, name: "Google Chrome",
                                executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    #expect(InUseChecker(snapshot: SystemSnapshot(processes: [chrome]), now: Date()).state(for: cache, rule: byName)
        == .inUse([.processRunning(name: "Google Chrome")]))

    let byApp = rule("chrome", .path(PathMatch(paths: ["~/x"])), safety: .safe, bundleIds: ["com.google.Chrome"])
    let app = RunningProcess(pid: 11, name: "Google Chrome", appBundleId: "com.google.Chrome", appName: "Google Chrome")
    #expect(InUseChecker(snapshot: SystemSnapshot(processes: [app]), now: Date()).state(for: cache, rule: byApp)
        == .inUse([.appRunning(name: "Google Chrome")]))

    // Names are exact: argv0 and the executable's last component count, case matters.
    let helper = RunningProcess(pid: 12, name: "Google Chrome H", argv0: "/opt/tools/npm")
    let npmRule = rule("npm", .path(PathMatch(paths: ["~/x"])), safety: .safe, processes: ["npm", "Google chrome"])
    #expect(InUseChecker(snapshot: SystemSnapshot(processes: [helper, chrome]), now: Date()).state(for: cache, rule: npmRule)
        == .inUse([.processRunning(name: "npm")]))
}

@Test func allReasonsInOrder() async throws {
    try await withFixture { fx in
        let freshWeb = try #require(try await fx.results(nodeModules)[fx.path("Desktop/projects/fresh-web/node_modules")])
        let busy = rule("stale-node-modules", nodeModules.match, staleDays: 14, processes: ["node"], bundleIds: ["com.microsoft.VSCode"])
        let processes = [
            RunningProcess(pid: 30, name: "node", cwd: fx.path("Desktop/projects/fresh-web")),
            RunningProcess(pid: 31, name: "Electron", appBundleId: "com.microsoft.VSCode", appName: "Code"),
            RunningProcess(pid: 32, name: "node", cwd: fx.path("Desktop/projects/fresh-web")),
        ]
        let state = InUseChecker(snapshot: SystemSnapshot(processes: processes), now: fx.now).state(for: freshWeb, rule: busy)
        #expect(state == .inUse([
            .appRunning(name: "Code"),
            .processRunning(name: "node"),
            .workingInProject(processName: "node", pid: 30),
            .workingInProject(processName: "node", pid: 32),
            .recentlyChanged(days: 2),
        ]))
    }
}

// MARK: - Simulator runtimes

@Test func runtimeParserReadsSavedOutput() throws {
    let runtimes = try #require(SystemSnapshotter.parseRuntimes(try resourceData("runtime-list")))
    #expect(runtimes.count == 4)
    #expect(Set(runtimes.map(\.platform)) == ["iOS"])
    #expect(runtimes.map(\.version) == ["27.2", "27.2", "26.2", "18.6"])
    #expect(Set(runtimes.map(\.identifier)) == [
        "22222222-2222-4222-8222-000000000002", "44444444-4444-4444-8444-000000000004",
        "66666666-6666-4666-8666-000000000006", "88888888-8888-4888-8888-000000000008",
    ])
    let assets = "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime/"
    let byVersion = Dictionary(grouping: runtimes, by: \.version)
    // path is the .asset folder: from "path" (AssetData or a disk image inside it) or, failing that, "parentImagePath".
    #expect(byVersion["26.2"]?.first?.path == assets + String(repeating: "e", count: 40) + ".asset")
    #expect(byVersion["18.6"]?.first?.path == assets + String(repeating: "10", count: 20) + ".asset")
    #expect(runtimes.allSatisfy { $0.path?.hasPrefix(assets) == true && $0.path?.hasSuffix(".asset") == true })
    let ios186 = try #require(byVersion["18.6"]?.first)
    #expect(ios186.build == "22G10")
    #expect(ios186.sizeBytes == 8_800_000_000)
    #expect(ios186.lastUsedAt == ISO8601DateFormatter().date(from: "2026-09-01T12:00:00Z"))
    #expect(ios186.runtimeIdentifier == "com.apple.CoreSimulator.SimRuntime.iOS-18-6")
    #expect(byVersion["27.2"]?.allSatisfy { $0.lastUsedAt == nil } == true)

    #expect(SystemSnapshotter.parseBooted(try resourceData("devices-booted"), runtimes: runtimes)
        == ["66666666-6666-4666-8666-000000000006"])
    #expect(SystemSnapshotter.parseBooted(try resourceData("devices-none-booted"), runtimes: runtimes) == [])
    #expect(SystemSnapshotter.parseRuntimes(Data("not json".utf8)) == nil)
}

private let assets = "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime/"

/// A runtime at `<letter>.asset`, its runtime identifier from the version and device suffix.
private func runtime(_ id: String, _ version: String, build: String? = nil, device: String? = nil,
                     platform: String = "iOS", identified: Bool = true) -> SimulatorRuntime {
    let runtimeIdentifier = "com.apple.CoreSimulator.SimRuntime.\(platform)-"
        + version.replacingOccurrences(of: ".", with: "-") + (device.map { "-" + $0 } ?? "")
    return SimulatorRuntime(identifier: id, platform: platform, version: version, build: build, path: assets + id + ".asset",
                            runtimeIdentifier: identified ? runtimeIdentifier : nil)
}

private let runtimeRule = rule("simulator-runtimes", .path(PathMatch(paths: [assets + "*.asset"])), safety: .review)
private let duo = SimulatorDevices(countByRuntime: ["com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4": 1],
                                   namesBySuffix: ["iPhone19-4": "iPhone Duo"])

private func state(_ id: String, _ runtimes: [SimulatorRuntime], devices: SimulatorDevices? = duo,
                   booted: Set<String> = []) -> InUseState {
    InUseChecker(snapshot: SystemSnapshot(runtimes: runtimes, bootedRuntimeIdentifiers: booted, simulatorDevices: devices),
                 now: Date()).state(for: plainResult(assets + id + ".asset"), rule: runtimeRule)
}

@Test func runtimeProtection() {
    let runtimes = [runtime("a", "17.5"), runtime("b", "18.0"), runtime("c", "18.2")]
    #expect(state("c", runtimes, booted: ["a"]) == .inUse([.newestRuntime(platform: "iOS", version: "18.2")]))
    #expect(state("a", runtimes, booted: ["a"]) == .inUse([.runtimeBooted(platform: "iOS", version: "17.5")]))
    #expect(state("b", runtimes, booted: ["a"]) == .free)
    #expect(state("z", runtimes) == .inUse([.unknownRuntime]))
    let checker = InUseChecker(snapshot: SystemSnapshot(runtimes: runtimes, bootedRuntimeIdentifiers: ["a"],
                                                        simulatorDevices: duo), now: Date())
    // A folder holding runtimes is protected by what it holds; whole components only.
    #expect(checker.state(for: plainResult(String(assets.dropLast())), rule: runtimeRule)
        == .inUse([.newestRuntime(platform: "iOS", version: "18.2"), .runtimeBooted(platform: "iOS", version: "17.5")]))
    #expect(checker.state(for: plainResult(assets + "b.assets"), rule: runtimeRule) == .inUse([.unknownRuntime]))
}

@Test func aDeviceSpecificRuntimeIsKeptWhenANewerGeneralOneExists() {
    let runtimes = [runtime("general272", "27.2", build: "24B5010"), runtime("duo", "27.2", build: "24B9020s", device: "iPhone19-4"),
                    runtime("general273", "27.3", build: "24C5")]
    #expect(state("duo", runtimes)
        == .inUse([.newestRuntime(platform: "iOS", version: "27.2", device: "iPhone Duo")]))
    #expect(state("general273", runtimes) == .inUse([.newestRuntime(platform: "iOS", version: "27.3")]))
    // The general 27.2 has a newer runtime in its own group; the iPhone Duo's devices keep theirs.
    #expect(state("general272", runtimes) == .free)
    // A newer runtime for the same device replaces it.
    let newerDuo = runtimes + [runtime("duo2", "27.3", device: "iPhone19-4")]
    #expect(state("duo", newerDuo) == .free)
    #expect(state("duo2", newerDuo) == .inUse([.newestRuntime(platform: "iOS", version: "27.3", device: "iPhone Duo")]))
    // Each platform is its own group.
    let watch = runtimes + [runtime("watch", "12.0", platform: "watchOS")]
    #expect(state("watch", watch) == .inUse([.newestRuntime(platform: "watchOS", version: "12.0")]))
}

@Test func versionsCompareAsNumbers() {
    #expect(SystemSnapshotter.compareVersions("27.10", "27.9") == .orderedDescending)
    #expect(SystemSnapshotter.compareVersions("27.2", "27.2.0") == .orderedSame)
    let runtimes = [runtime("nine", "27.9"), runtime("ten", "27.10")]
    #expect(state("ten", runtimes) == .inUse([.newestRuntime(platform: "iOS", version: "27.10")]))
    #expect(state("nine", runtimes) == .free)
}

@Test func theHigherBuildWinsATie() {
    #expect(SystemSnapshotter.compareBuilds("24B9020s", "24B5010") == .orderedDescending)
    #expect(SystemSnapshotter.compareBuilds("24B5010", "24C1") == .orderedAscending)
    #expect(SystemSnapshotter.compareBuilds("24B5010", "24B5010a") == .orderedAscending)
    #expect(SystemSnapshotter.compareBuilds(nil, "1A1") == .orderedAscending)
    #expect(SystemSnapshotter.compareBuilds("24B5010", "24B5010") == .orderedSame)
    let runtimes = [runtime("older", "27.2", build: "24B5010"), runtime("newer", "27.2", build: "24B8200")]
    #expect(state("newer", runtimes) == .inUse([.newestRuntime(platform: "iOS", version: "27.2")]))
    #expect(state("older", runtimes) == .free)
    // The list's order never changes the choice.
    #expect(state("older", runtimes.reversed()) == .free)
}

@Test func anUnreadableDependencyKeepsTheRuntime() {
    let runtimes = [runtime("a", "26.2"), runtime("b", "27.2")]
    // simctl list devices failed: which runtime a device needs is unknown, so every runtime is kept.
    #expect(state("a", runtimes, devices: nil) == .inUse([.unknownRuntime]))
    #expect(state("b", runtimes, devices: nil) == .inUse([.unknownRuntime]))
    #expect(InUseReason.unknownRuntime.plainText == "Could not be matched to a simulator runtime")
    // A runtime without a runtime identifier cannot be matched to its devices.
    let unidentified = [runtime("a", "26.2", identified: false), runtime("b", "27.2")]
    #expect(state("a", unidentified) == .inUse([.unknownRuntime]))
    #expect(state("b", unidentified) == .inUse([.newestRuntime(platform: "iOS", version: "27.2")]))
}

@Test func runtimeReasonTexts() {
    #expect(InUseReason.newestRuntime(platform: "iOS", version: "27.2").plainText == "Newest iOS runtime (27.2)")
    #expect(InUseReason.newestRuntime(platform: "iOS", version: "27.2", device: "iPhone Duo").plainText
        == "Newest iOS runtime for iPhone Duo (27.2)")
    #expect(InUseReason.newestRuntime(platform: "iOS", version: "27.2", build: "24B5010").plainText
        == "Newest iOS runtime (27.2, 24B5010)")
    // Two kept runtimes that would read the same show their builds: here two device runtimes whose device types share
    // a name.
    let twins = SimulatorDevices(namesBySuffix: ["iPhone19-4": "iPhone Duo", "iPhone19-5": "iPhone Duo"])
    let runtimes = [runtime("x", "27.2", build: "24B1", device: "iPhone19-4"), runtime("y", "27.2", build: "24B2", device: "iPhone19-5")]
    #expect(state("x", runtimes, devices: twins)
        == .inUse([.newestRuntime(platform: "iOS", version: "27.2", device: "iPhone Duo", build: "24B1")]))
    #expect(state("y", runtimes, devices: twins).reasonTexts == ["Newest iOS runtime for iPhone Duo (27.2, 24B2)"])
    // A device type simctl did not name: the suffix stands in.
    #expect(state("x", runtimes, devices: SimulatorDevices()).reasonTexts == ["Newest iOS runtime for iPhone19-4 (27.2)"])
}

@Test func deviceSuffixAndSimctlDeviceLists() throws {
    #expect(SystemSnapshotter.deviceSuffix(runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iPhone19-4")
    #expect(SystemSnapshotter.deviceSuffix(runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2") == nil)
    #expect(SystemSnapshotter.deviceSuffix(runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.watchOS-12-0") == nil)
    #expect(SystemSnapshotter.deviceSuffix(runtimeIdentifier: "not a runtime") == nil)
    #expect(SystemSnapshotter.parseDeviceTypeNames(try resourceData("devicetypes"))
        == ["iPhone19-2": "iPhone 18 Pro", "iPhone19-4": "iPhone Duo"])
    #expect(SystemSnapshotter.parseDeviceCounts(try resourceData("devices-booted"))
        == ["com.apple.CoreSimulator.SimRuntime.iOS-27-2": 0, "com.apple.CoreSimulator.SimRuntime.iOS-26-2": 1,
            "com.apple.CoreSimulator.SimRuntime.iOS-18-6": 0])
    #expect(SystemSnapshotter.parseDeviceCounts(Data("[]".utf8)) == nil)
    #expect(SystemSnapshotter.parseDeviceTypeNames(Data("{}".utf8)) == nil)
}

private extension InUseState {
    var reasonTexts: [String] {
        if case .inUse(let reasons) = self { return reasons.map(\.plainText) }
        return []
    }
}

// MARK: - Live

@Test func scriptsRunByAnInterpreterCountByTheirName() {
    let cache = plainResult("/Users/someone/.npm/_cacache")
    let npmRule = rule("npm-cache", .path(PathMatch(paths: ["~/.npm/_cacache"])), safety: .safe, processes: ["npm"])
    func state(_ process: RunningProcess) -> InUseState {
        InUseChecker(snapshot: SystemSnapshot(processes: [process]), now: Date()).state(for: cache, rule: npmRule)
    }
    // npm running as a node script.
    let npmScript = RunningProcess(pid: 20, name: "node", executablePath: "/opt/homebrew/Cellar/node/24.0.0/bin/node",
                                   argv0: "node", argv1: "/opt/homebrew/bin/npm")
    #expect(state(npmScript) == .inUse([.processRunning(name: "npm")]))
    #expect(npmScript.processNames.contains("npm"))

    // Another node script is not npm.
    let otherScript = RunningProcess(pid: 21, name: "node", executablePath: "/usr/local/bin/node", argv0: "node",
                                     argv1: "/Users/x/.local/share/claude/versions/2.1.0/claude")
    #expect(state(otherScript) == .free)

    // A plain npm binary still counts.
    #expect(state(RunningProcess(pid: 22, name: "npm", executablePath: "/usr/local/bin/npm")) == .inUse([.processRunning(name: "npm")]))

    // argv1 of a process that is not an interpreter never counts.
    #expect(state(RunningProcess(pid: 23, name: "git", executablePath: "/usr/bin/git", argv0: "git", argv1: "npm")) == .free)
    // The executable's name decides too (a renamed command name), and versioned Python counts.
    let python = RunningProcess(pid: 24, name: "Python", executablePath: "/opt/homebrew/bin/python3.12", argv1: "/opt/homebrew/bin/npm")
    #expect(state(python) == .inUse([.processRunning(name: "npm")]))
}

@Test(.tags(.system), .unlessSystemSkipped) func liveProcessListReadsTheFirstArgument() {
    // This test process runs with arguments, so argv1 is read; argv0 is still read.
    let me = SystemSnapshotter.processes().first { $0.pid == getpid() }
    #expect(me?.argv0 != nil)
    #expect(me?.argv1 == CommandLine.arguments.dropFirst().first)
}

@Test(.tags(.system), .unlessSystemSkipped) func liveProcessListIsQuickAndIncludesThisProcess() {
    // The fastest of three reads, so other test processes busy at the same moment do not count against it.
    var processes: [RunningProcess] = []
    var elapsed = Double.infinity
    for _ in 0..<3 {
        let started = Date()
        processes = SystemSnapshotter.processes()
        elapsed = min(elapsed, Date().timeIntervalSince(started))
    }
    #expect(elapsed < 1, "took \(elapsed) s")
    let me = processes.first { $0.pid == getpid() }
    #expect(me != nil)
    #expect(me?.cwd != nil)
    #expect(me?.executablePath != nil)
    #expect(processes.allSatisfy { $0.pid > 0 })
}

// MARK: - Final check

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

@Test(.tags(.system), .unlessSystemSkipped) func finalCheckCombinesGuardAndInUse() async throws {
    try await withFixture { fx in
        let safetyGuard = fx.safetyGuard()

        // A guard denial comes back unchanged.
        let document = plainResult(fx.path("Documents/Report.pages"))
        let leftover = rule("generic", .leftover(LeftoverMatch(generic: true)), safety: .review)
        let personal = await safetyGuard.finalCheck(RemovalRequest(result: document, rule: leftover, method: .trash),
                                                    result: document, rule: leftover, now: fx.now)
        #expect(personal == .denied(.personalFolder))

        // A process of our own, started in the project, keeps it in use. It exits by itself; nothing is signalled.
        let oldWeb = try #require(try await fx.results(nodeModules)[fx.path("Desktop/projects/old-web/node_modules")])
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        sleeper.currentDirectoryURL = URL(fileURLWithPath: fx.path("Desktop/projects/old-web/src"))
        try sleeper.run()
        defer {
            sleeper.terminate()  // the test's own child
            sleeper.waitUntilExit()
        }
        try #require(await waitUntilListed(pid: sleeper.processIdentifier, name: "sleep"))
        let busy = await safetyGuard.finalCheck(RemovalRequest(result: oldWeb, rule: nodeModules, method: .delete),
                                                result: oldWeb, rule: nodeModules, now: fx.now)
        #expect(busy == .denied(.inUse([.workingInProject(processName: "sleep", pid: sleeper.processIdentifier)])))

        // Stale, allowed and nothing running there.
        let rusty = try #require(try await fx.results(rustTarget)[fx.path("Desktop/projects/rusty/target")])
        let free = await safetyGuard.finalCheck(RemovalRequest(result: rusty, rule: rustTarget, method: .delete),
                                                result: rusty, rule: rustTarget, now: fx.now)
        #expect(free == .allowed)
    }
}

@Test func finalCheckReadsFreshDates() async throws {
    try await withFixture { fx in
        let oldWeb = try #require(try await fx.results(nodeModules)[fx.path("Desktop/projects/old-web/node_modules")])
        #expect(oldWeb.isStale(staleDays: 14, now: fx.now))
        try FileManager.default.setAttributes([.modificationDate: fx.now],
                                              ofItemAtPath: fx.path("Desktop/projects/old-web/package.json"))
        let decision = await fx.safetyGuard().finalCheck(RemovalRequest(result: oldWeb, rule: nodeModules, method: .delete),
                                                         result: oldWeb, rule: nodeModules, now: fx.now)
        #expect(decision == .denied(.inUse([.recentlyChanged(days: 0)])))
    }
}

@Test(.tags(.system), .unlessSystemSkipped) func inUseChecksChangeNothingOnDisk() async throws {
    try await withFixture { fx in
        let found = try await fx.results(nodeModules)
        let before = snapshot(fx.root)
        let live = await SystemSnapshotter.take(includeRuntimes: false)
        let checker = InUseChecker(snapshot: live, now: fx.now)
        for result in found.values {
            _ = checker.state(for: result, rule: nodeModules)
            _ = await fx.safetyGuard().finalCheck(RemovalRequest(result: result, rule: nodeModules, method: .delete),
                                                  result: result, rule: nodeModules, now: fx.now)
        }
        #expect(snapshot(fx.root) == before)
    }
}

@Test func bundleIdWildcardMarksAppRunning() {
    let cache = plainResult("/Users/someone/Library/Application Support/Adobe/Common/Media Cache Files")
    let adobe = rule("adobe-media-cache", .path(PathMatch(paths: ["~/x"])), safety: .safe,
                     bundleIds: ["com.adobe.PremierePro.*"])
    let premiere = RunningProcess(pid: 40, name: "Adobe Premiere Pro 2025", appBundleId: "com.adobe.PremierePro.25",
                                  appName: "Adobe Premiere Pro 2025")
    let lookalike = RunningProcess(pid: 41, name: "Other", appBundleId: "com.adobe.PremierePros.25", appName: "Other")
    #expect(InUseChecker(snapshot: SystemSnapshot(processes: [premiere]), now: Date()).state(for: cache, rule: adobe)
        == .inUse([.appRunning(name: "Adobe Premiere Pro 2025")]))
    #expect(InUseChecker(snapshot: SystemSnapshot(processes: [lookalike]), now: Date()).state(for: cache, rule: adobe)
        == .free)
}
