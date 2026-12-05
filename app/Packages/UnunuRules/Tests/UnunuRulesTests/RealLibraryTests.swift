// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuFixtures
@testable import UnunuRules

// The real launch library, rules/rules.json.

private func realLibrary() throws -> LoadResult {
    try RuleLoader.load(data: try Data(contentsOf: repositoryRoot.appendingPathComponent("rules/rules.json")), appVersion: "0.1.0")
}

@Test func realLibraryLoadsAllRules() throws {
    let result = try realLibrary()
    #expect(result.skippedRules.isEmpty)
    #expect(result.unknownKeys.isEmpty, "\(result.unknownKeys)")
    #expect(result.library.rules.count == 70)
    #expect(Set(result.library.rules.map(\.id)).count == 70)
    #expect(result.library.version == "0.3.1")
    #expect(result.library.neverLeftover == ["Autodesk", "com.autodesk.fusion360", "CrashReporter", "Google",
                                              "com.google.Keystone", "Microsoft", "com.microsoft.autoupdate2"])
}

/// The real library with every minSize, and the minFileSize of large-old-downloads, set to 0.
private func anySizeLibrary() throws -> RuleLibrary {
    var library = try realLibrary().library
    for index in library.rules.indices {
        library.rules[index].minSize = 0
        if case .filetype(var match) = library.rules[index].match, match.minFileSize != nil {
            match.minFileSize = 0
            library.rules[index].match = .filetype(match)
        }
    }
    return library
}

@Test func realLibraryLaunchRulesOnTheFixture() async throws {
    let library = try anySizeLibrary()
    try await withFixture { fx in
        try fx.oldFile("Movies/CacheClip/clip-0001.dvcc", daysOld: 5)
        let report = try await RuleMatcher.matchAll(library, context: fx.context)
        var rulesByPath: [String: [String]] = [:]
        for result in report.results { rulesByPath[result.path, default: []].append(result.ruleId) }
        func rules(_ relative: String) -> [String] { rulesByPath[fx.path(relative)] ?? [] }

        #expect(rules("Library/Caches/Google/Chrome") == ["chrome-cache"])
        #expect(rules("Downloads/Old-Installer.dmg") == ["old-installers"])
        #expect(rules("Downloads/Setup.pkg") == ["old-installers"])
        #expect(rules("Downloads/New-Installer.dmg").isEmpty)
        #expect(rules("Downloads/screen-recording.mov") == ["large-old-downloads"])
        for leftover in ["Library/Application Support/Maxon", "Library/Application Support/Redshift",
                         "Library/Preferences/com.maxon.cinema4d.plist", "Library/Caches/com.redshift3d.redshift"] {
            #expect(rules(leftover) == ["maxon-leftovers"], "\(leftover)")
        }
        let figma = fx.path("Library/Application Support/Figma")
        #expect(!report.results.contains { $0.path == figma || ($0.path.hasPrefix(figma + "/") && $0.ruleId.hasSuffix("leftovers")) })
        let autodesk = fx.path("Library/Application Support/Autodesk")
        #expect(!report.results.contains { $0.path == autodesk || $0.path.hasPrefix(autodesk + "/") })

        let logs = try FileManager.default.contentsOfDirectory(atPath: fx.path("Library/Logs"))
        #expect(!logs.isEmpty)
        for name in logs { #expect(rules("Library/Logs/\(name)") == ["user-logs"], "\(name)") }

        // Documents, Pictures and Movies only where a rule names the path literally.
        #expect(rules("Movies/CacheClip") == ["davinci-resolve-cache"])
        for folder in ["Documents", "Pictures", "Movies"] {
            let base = fx.path(folder)
            let inside = report.results.map(\.path).filter { $0 == base || $0.hasPrefix(base + "/") }
            #expect(inside.allSatisfy { $0 == fx.path("Movies/CacheClip") }, "\(inside)")
        }
        #expect(Set(report.results.map(\.path)).count == report.results.count)
    }
}

@Test func realLibraryReportsAnOldArchiveOnce() async throws {
    let library = try anySizeLibrary()
    try await withFixture { fx in
        // Old enough for old-archives (60 days) and large-old-downloads (90 days); minFileSize is 0 in the copy.
        try fx.oldFile("Downloads/project-export.zip", daysOld: 100)
        let report = try await RuleMatcher.matchAll(library, context: fx.context)
        let zip = fx.path("Downloads/project-export.zip")
        #expect(report.results.filter { $0.path == zip }.map(\.ruleId) == ["old-archives"])
        #expect(report.overlaps.contains(MatchOverlap(outerRuleId: "old-archives", outerPath: zip,
                                                      innerRuleId: "large-old-downloads", innerPath: zip)))
    }
}

@Test func realLibraryPnpmStoresByVersion() async throws {
    let library = try anySizeLibrary()
    try await withFixture { fx in
        try fx.oldFile("Library/pnpm/store/v11/files/00/blob", daysOld: 5)
        let report = try await RuleMatcher.matchAll(library, context: fx.context)
        let pnpm = report.results.filter { $0.ruleId.hasPrefix("pnpm-") }.map { "\($0.ruleId) \($0.path)" }.sorted()
        #expect(pnpm == ["pnpm-old-stores \(fx.path("Library/pnpm/store/v10"))",
                         "pnpm-store \(fx.path("Library/pnpm/store/v11"))"])
    }
}

@Test func realLibraryTextIsComplete() throws {
    for rule in try realLibrary().library.rules {
        for (field, text) in [("name", rule.name), ("explain", rule.explain), ("after", rule.after), ("source", rule.source),
                              ("regenerate", rule.regenerate ?? "")] {
            #expect(!text.contains("\u{2014}") && !text.contains("\u{2013}"), "\(rule.id).\(field) has a dash")
            if field != "regenerate" { #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty, "\(rule.id).\(field) is empty") }
        }
        if rule.safety == .rebuildable { #expect(!(rule.regenerate ?? "").isEmpty, "\(rule.id) needs regenerate") }
    }
}

@Test func realLibraryMatchesTheFixture() async throws {
    let library = try realLibrary().library
    let anySize = try anySizeLibrary()

    try await withFixture { fx in
        let caches = [".npm/_cacache", "Library/Developer/Xcode/DerivedData/Ununu-fixture", "Library/Caches/Homebrew",
                      "Library/Caches/org.swift.swiftpm", ".gradle/caches"].map(fx.path)
        let projects = ["Desktop/projects/old-web/node_modules", "Desktop/projects/old-web/.next",
                        "Desktop/projects/rusty/target", "Desktop/projects/py-tool/.venv"].map(fx.path)

        // Real sizes: the fixture's small caches stay under every minSize.
        let real = Set(try await RuleMatcher.matchAll(library, context: fx.context).results.map(\.path))
        for path in caches { #expect(!real.contains(path), "\(path) is below its minSize") }

        // minSize 0: what the rules can see.
        let report = try await RuleMatcher.matchAll(anySize, context: fx.context)
        #expect(report.errors.isEmpty || report.errors.allSatisfy { $0.message.contains("Locked") }, "\(report.errors)")
        let found = Set(report.results.map(\.path))
        for path in caches + projects { #expect(found.contains(path), "\(path) not found") }
        for path in ["Desktop/projects/orphan-target/target", "Desktop/notes/node_modules"].map(fx.path) {
            #expect(!found.contains(path), "\(path) has no marker")
        }
        for folder in ["Documents", "Pictures", "Movies"] {
            #expect(!found.contains { $0 == fx.path(folder) || $0.hasPrefix(fx.path(folder) + "/") }, "\(folder) matched")
        }
        let src = fx.path("Desktop/projects/old-web/src")
        #expect(!found.contains { $0 == src || $0.hasPrefix(src + "/") })
        #expect(!found.contains(fx.path("Desktop/projects/old-web")))
    }
}

@Test func pnpmStoreIsOnlyPrunedByPnpm() throws {
    let rule = try #require(try realLibrary().library.rules.first { $0.id == "pnpm-store" })
    #expect(rule.action.preferred == .command(CommandStep(run: ["pnpm", "store", "prune"])))
    #expect(!rule.action.steps.contains(.trash) && !rule.action.steps.contains(.delete))
}

@Test func simulatorRuntimesAreOnlyDeletedByXcrun() throws {
    let rule = try #require(try realLibrary().library.rules.first { $0.id == "simulator-runtimes" })
    #expect(rule.action.preferred
        == .command(CommandStep(run: ["xcrun", "simctl", "runtime", "delete", AllowedCommands.runtimeIdentifierPlaceholder])))
    #expect(rule.action.fallback == ActionStep.none)
    #expect(!rule.action.steps.contains(.trash) && !rule.action.steps.contains(.delete))
}

@Test func progressReportsEveryRuleOnceAndWhatItFound() async throws {
    let library = try anySizeLibrary()
    try await withFixture { fx in
        let steps = Steps()
        let report = try await RuleMatcher.matchAll(library, context: fx.context) { steps.append($0) }
        let all = steps.all
        #expect(all.last?.rulesCompleted == library.rules.count)
        #expect(all.allSatisfy { $0.rulesTotal == library.rules.count })
        #expect(all.map(\.rulesCompleted) == all.map(\.rulesCompleted).sorted())
        let finished = all.flatMap(\.finishedRuleIds)
        #expect(finished.sorted() == library.rules.map(\.id).sorted())
        // Every reported path is in the report or was cut as a duplicate path.
        let reported = Set(all.flatMap(\.results).map(\.path))
        #expect(Set(report.results.map(\.path)).isSubset(of: reported))
    }
}

private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [MatchProgress] = []
    func append(_ step: MatchProgress) { lock.withLock { steps.append(step) } }
    var all: [MatchProgress] { lock.withLock { steps } }
}

/// JetBrains' system folder also holds Local History, which can be the only copy of uncommitted edits. No rule
/// may ever match it, the folder around it, or anything inside it.
@Test func jetBrainsLocalHistoryIsNeverMatched() async throws {
    let library = try anySizeLibrary()
    try await withFixture { fx in
        let product = "Library/Caches/JetBrains/IntelliJIdea2025.3"
        for folder in ["caches", "index", "compile-server", "jcef_cache", "vcs-log", "external_build_system", "projects",
                       "LocalHistory", "LocalHistory/changes"] {
            try fx.oldFile("\(product)/\(folder)/data.bin", daysOld: 30)
        }
        let report = try await RuleMatcher.matchAll(library, context: fx.context)
        let jetbrains = fx.path("Library/Caches/JetBrains")
        let localHistory = fx.path(product + "/LocalHistory")
        for result in report.results where result.path == jetbrains || result.path.hasPrefix(jetbrains + "/") {
            #expect(result.path != jetbrains && result.path != fx.path(product), "\(result.ruleId) matched \(result.path)")
            #expect(result.path != localHistory && !result.path.hasPrefix(localHistory + "/"), "\(result.ruleId) matched \(result.path)")
        }
        func rules(_ folder: String) -> [String] { report.results.filter { $0.path == fx.path("\(product)/\(folder)") }.map(\.ruleId) }
        for folder in ["caches", "index", "compile-server", "jcef_cache"] { #expect(rules(folder) == ["jetbrains-caches"], "\(folder)") }
        for folder in ["vcs-log", "external_build_system", "projects"] { #expect(rules(folder) == ["jetbrains-project-data"], "\(folder)") }
        #expect(library.rules.first { $0.id == "jetbrains-caches" }?.safety == .safe)
        #expect(library.rules.first { $0.id == "jetbrains-project-data" }?.safety == .review)
    }
}

@Test func yarnBerryAndOtherPnpmStoresHaveTheirOwnRules() async throws {
    let library = try anySizeLibrary()
    try await withFixture { fx in
        try fx.oldFile(".yarn/berry/cache/pkg.zip", daysOld: 30)
        try fx.oldFile(".pnpm-store/v3/files/00/blob", daysOld: 30)
        let report = try await RuleMatcher.matchAll(library, context: fx.context)
        #expect(report.results.filter { $0.path == fx.path(".yarn/berry/cache") }.map(\.ruleId) == ["yarn-berry-cache"])
        #expect(report.results.filter { $0.path == fx.path(".pnpm-store/v3") }.map(\.ruleId) == ["pnpm-other-stores"])
    }
}

/// No rule runs a command that can remove container data or installed Homebrew packages.
@Test func realLibraryCommandsAreGentle() throws {
    var commands: [[String]] = []
    for rule in try realLibrary().library.rules {
        for step in [rule.action.preferred, rule.action.fallback] {
            if case .command(let command)? = step { commands.append(command.run) }
        }
    }
    #expect(!commands.contains { $0.first == "brew" })
    for docker in commands where docker.first == "docker" {
        #expect(docker == ["docker", "builder", "prune", "--force"], "\(docker)")
    }
    for run in commands { #expect(AllowedCommands.entry(forTemplate: run) != nil, "\(run)") }
}
