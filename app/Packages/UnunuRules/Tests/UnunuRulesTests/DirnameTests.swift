// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
@testable import UnunuRules

// The dirname matcher. Fixture helpers are in MatcherTests.swift.

private func dirnameRule(_ id: String, _ names: [String], _ markers: [String], staleDays: Int = 0,
                         minSize: Int64 = 0) -> Rule {
    Rule(id: id, name: id, category: .developer, explain: "e", after: "a", safety: .rebuildable, stage: 1, source: "s",
         regenerate: "r", minSize: minSize, inUse: InUse(staleDays: staleDays),
         match: .dirname(DirnameMatch(names: names, withinMarker: markers)), action: RuleAction(preferred: .delete))
}

private let nodeModules = dirnameRule("node-modules", ["node_modules"], ["package.json"], staleDays: 14)

private func paths(_ results: [RuleMatchResult]) -> Set<String> { Set(results.map(\.path)) }

@Test func nodeModulesNeedPackageJson() async throws {
    try await withFixture { fx in
        let results = try await RuleMatcher.match(nodeModules, context: fx.context)
        #expect(paths(results) == [
            fx.path("Desktop/projects/old-web/node_modules"),
            fx.path("Desktop/projects/fresh-web/node_modules"),
            fx.path("Desktop/projects/pnpm-app/node_modules"),
        ])
        #expect(!paths(results).contains(fx.path("Desktop/notes/node_modules")))
        let oldWeb = try #require(results.first { $0.path.hasSuffix("old-web/node_modules") })
        #expect(oldWeb.kind == .folder)
        #expect(oldWeb.projectPath == fx.path("Desktop/projects/old-web"))
        #expect(oldWeb.projectNewestModification != nil)
        #expect(oldWeb.fullyReadable)
    }
}

@Test func rustTargetNeedsCargoToml() async throws {
    try await withFixture { fx in
        let results = try await RuleMatcher.match(dirnameRule("target", ["target"], ["Cargo.toml"]), context: fx.context)
        #expect(results.map(\.path) == [fx.path("Desktop/projects/rusty/target")])
    }
}

@Test func hiddenFolderNamesMatch() async throws {
    try await withFixture { fx in
        let next = try await RuleMatcher.match(dirnameRule("next", [".next"], ["package.json"]), context: fx.context)
        #expect(next.map(\.path) == [fx.path("Desktop/projects/old-web/.next")])
        let venv = try await RuleMatcher.match(
            dirnameRule("venv", [".venv"], ["pyproject.toml", "requirements.txt", "setup.py"]), context: fx.context)
        #expect(venv.map(\.path) == [fx.path("Desktop/projects/py-tool/.venv")])
    }
}

@Test func pnpmProjectModulesFreeNothing() async throws {
    try await withFixture { fx in
        let results = try await RuleMatcher.match(nodeModules, context: fx.context)
        let pnpm = try #require(results.first { $0.path == fx.path("Desktop/projects/pnpm-app/node_modules") })
        #expect(pnpm.allocatedSize == 0)
        #expect(pnpm.sharedElsewhereBytes == 3_932_160)
    }
}

@Test func plainNodeModulesSizeIsExact() async throws {
    try await withFixture { fx in
        let results = try await RuleMatcher.match(nodeModules, context: fx.context)
        let oldWeb = try #require(results.first { $0.path == fx.path("Desktop/projects/old-web/node_modules") })
        #expect(oldWeb.allocatedSize == 40 * 64 * KB)
        #expect(oldWeb.sharedElsewhereBytes == 0)
        #expect(oldWeb.fileCount == 40)
    }
}

@Test func stalenessFacts() async throws {
    try await withFixture { fx in
        let results = try await RuleMatcher.match(nodeModules, context: fx.context)
        let now = fx.manifest.createdAt
        let oldWeb = try #require(results.first { $0.path.hasSuffix("old-web/node_modules") })
        let freshWeb = try #require(results.first { $0.path.hasSuffix("fresh-web/node_modules") })
        #expect(oldWeb.isStale(staleDays: 14, now: now))
        #expect(!freshWeb.isStale(staleDays: 14, now: now))
        #expect(oldWeb.isStale(staleDays: 0, now: now))
        #expect(freshWeb.isStale(staleDays: 0, now: now))

        // A missing date is not stale.
        var undated = oldWeb
        undated.projectNewestModification = nil
        #expect(!undated.isStale(staleDays: 14, now: now))
        undated = oldWeb
        undated.newestModification = nil
        #expect(!undated.isStale(staleDays: 14, now: now))
    }
}

@Test func projectActivityKeepsOldFolderRecent() async throws {
    try await withFixture { fx in
        let now = fx.manifest.createdAt
        try FileManager.default.setAttributes([.modificationDate: now],
                                              ofItemAtPath: fx.path("Desktop/projects/old-web/src/index.js"))
        let results = try await RuleMatcher.match(nodeModules, context: fx.context)
        let oldWeb = try #require(results.first { $0.path.hasSuffix("old-web/node_modules") })
        let ownDate = try #require(oldWeb.newestModification)
        #expect(ownDate <= now.addingTimeInterval(-14 * 86_400), "node_modules itself is still old")
        #expect(!oldWeb.isStale(staleDays: 14, now: now))
    }
}

@Test func onlyTheOutermostMatchCounts() async throws {
    try await withFixture { fx in
        try fx.oldFile("Desktop/projects/old-web/node_modules/pkg-01/node_modules/inner/index.js")
        #expect(FileManager.default.fileExists(atPath: fx.path("Desktop/projects/old-web/node_modules/pkg-01/package.json")))
        let results = try await RuleMatcher.match(nodeModules, context: fx.context)
        let inOldWeb = results.filter { $0.path.contains("/old-web/") }
        #expect(inOldWeb.map(\.path) == [fx.path("Desktop/projects/old-web/node_modules")])

        // Also across rules: nothing inside a node_modules match is looked at by another rule.
        let library = RuleLibrary(version: "1.0.0", rules: [nodeModules, dirnameRule("inner", ["inner"], [])])
        let report = try await RuleMatcher.matchAll(library, context: fx.context)
        #expect(!report.results.contains { $0.ruleId == "inner" })
    }
}

@Test func projectRootsOverride() async throws {
    try await withFixture { fx in
        var context = fx.context
        context.projectRoots = ["~/Desktop/projects/rusty", "~/does-not-exist", fx.path("also/missing")]
        let library = RuleLibrary(version: "1.0.0", rules: [nodeModules, dirnameRule("target", ["target"], ["Cargo.toml"])])
        let report = try await RuleMatcher.matchAll(library, context: context)
        #expect(report.results.map(\.path) == [fx.path("Desktop/projects/rusty/target")])
        #expect(report.errors.isEmpty)
        #expect(report.unsupportedRuleIds.isEmpty)
    }
}

@Test func eachProjectRootIsWalkedOnce() async throws {
    try await withFixture { fx in
        let library = try libraryResource("sample-real")
        let walked = SeenRules()
        let report = try await RuleMatcher.matchAll(library, context: fx.context, progress: nil,
                                                    expand: RuleMatcher.defaultExpander) { walked.add($0) }
        #expect(walked.ids == [fx.path("Desktop"), fx.path("Documents")])
        #expect(report.unsupportedRuleIds.isEmpty)
        #expect(report.errors.isEmpty)
        let dirnameIds = Set(report.results.map(\.ruleId))
            .intersection(["stale-node-modules", "stale-next-build", "stale-rust-target", "stale-python-venv"])
        #expect(dirnameIds == ["stale-node-modules", "stale-next-build", "stale-rust-target", "stale-python-venv"])
    }
}

@Test func dirnameMatchingChangesNothingOnDisk() async throws {
    try await withFixture { fx in
        let before = try snapshot(fx.root)
        var context = fx.context
        context.projectRoots = ["~"]
        let library = try libraryResource("sample-real")
        let report = try await RuleMatcher.matchAll(library, context: context)
        #expect(report.results.contains { $0.projectPath != nil })
        #expect(try snapshot(fx.root) == before)
    }
}
