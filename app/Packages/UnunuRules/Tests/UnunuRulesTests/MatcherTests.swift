// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import Testing
import UnunuFixtures
@testable import UnunuRules

// MARK: - Fixture

/// A fixture home in a temporary folder, removed after the body runs.
struct Fixture {
    let root: URL
    let manifest: FixtureManifest
    /// Real path of the fixture home (the temporary folder sits behind the /var symlink).
    let home: String

    /// Real path of the fixture root, used as the system root (its /Library is the fixture's).
    var rootPath: String { Glob.realPath(root.path) }

    /// Fully inside the fixture: home, system root and app folders; Launch Services is not asked.
    var context: MatchContext {
        MatchContext(home: URL(fileURLWithPath: home), now: manifest.createdAt, applicationFolders: ["~/Applications"],
                     systemRoot: rootPath, isAppRegistered: nil)
    }

    func path(_ relative: String) -> String { home + "/" + relative }

    /// Writes a 4 KB file with an old modification date.
    func oldFile(_ relative: String, daysOld: Int = 60) throws {
        let url = URL(fileURLWithPath: path(relative))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: 4096).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: manifest.createdAt.addingTimeInterval(-Double(daysOld) * 86_400)], ofItemAtPath: url.path)
    }
}

func withFixture<T>(_ body: (Fixture) async throws -> T) async throws -> T {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-match-\(UUID().uuidString)")
    let manifest = try FixtureHome.build(at: root)
    defer { try? FixtureHome.remove(at: root) }
    let home = Glob.realPath(root.appendingPathComponent(FixtureHome.homeName).path)
    return try await body(Fixture(root: root, manifest: manifest, home: home))
}

func pathRule(_ id: String, _ paths: [String], minSize: Int64 = 0) -> Rule {
    Rule(id: id, name: id, category: .developer, explain: "e", after: "a", safety: .safe, stage: 2, source: "s",
         minSize: minSize, match: .path(PathMatch(paths: paths)), action: RuleAction(fallback: .trash))
}

func filetypeRule(_ id: String, _ folders: [String], _ extensions: [String],
                          olderThanDays: Int? = nil, minFileSize: Int64? = nil) -> Rule {
    Rule(id: id, name: id, category: .downloads, explain: "e", after: "a", safety: .review, stage: 4, source: "s",
         match: .filetype(FiletypeMatch(folders: folders, extensions: extensions, olderThanDays: olderThanDays,
                                        minFileSize: minFileSize)),
         action: RuleAction(fallback: .trash))
}

func libraryResource(_ name: String) throws -> RuleLibrary {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Resources"))
    return try RuleLoader.load(data: try Data(contentsOf: url), appVersion: "1.0.0").library
}

let KB: Int64 = 1024

// MARK: - Path matcher

@Test func pathMatchesNpmCache() async throws {
    try await withFixture { fx in
        let results = try await RuleMatcher.match(pathRule("npm", ["~/.npm/_cacache"]), context: fx.context)
        #expect(results.count == 1)
        let result = try #require(results.first)
        #expect(result.path == fx.path(".npm/_cacache"))
        #expect(result.kind == .folder)
        #expect(result.allocatedSize == Int64(5_242_880))
        #expect(result.fileCount == 20)
        #expect(result.fullyReadable)
        #expect(result.ruleId == "npm")
    }
}

@Test func globStarMatchesOneComponent() async throws {
    try await withFixture { fx in
        let results = try await RuleMatcher.match(pathRule("dd", ["~/Library/Developer/Xcode/DerivedData/*"]), context: fx.context)
        #expect(results.map(\.path) == [fx.path("Library/Developer/Xcode/DerivedData/Ununu-fixture")])
    }
}

@Test func globDoubleStarMatchesAnyDepth() async throws {
    try await withFixture { fx in
        let results = try await RuleMatcher.match(pathRule("dd", ["~/Library/**/DerivedData"]), context: fx.context)
        #expect(results.map(\.path) == [fx.path("Library/Developer/Xcode/DerivedData")])
    }
}

@Test func wildcardsSkipHiddenNamesUnlessAsked() async throws {
    try await withFixture { fx in
        let visible = try await RuleMatcher.match(pathRule("all", ["~/*"]), context: fx.context)
        let names = visible.map { ($0.path as NSString).lastPathComponent }
        #expect(!names.isEmpty)
        #expect(!names.contains(".npm") && !names.contains(".gradle"))
        #expect(names.allSatisfy { !$0.hasPrefix(".") })

        let hidden = try await RuleMatcher.match(pathRule("hidden", ["~/.*"]), context: fx.context)
        let hiddenNames = Set(hidden.map { ($0.path as NSString).lastPathComponent })
        #expect(hiddenNames.contains(".npm") && hiddenNames.contains(".gradle"))
    }
}

@Test func nestedExpansionKeepsOutermost() async throws {
    try await withFixture { fx in
        let results = try await RuleMatcher.match(
            pathRule("dev", ["~/Library/Developer", "~/Library/Developer/Xcode"]), context: fx.context)
        #expect(results.map(\.path) == [fx.path("Library/Developer")])
    }
}

@Test func missingPathGivesNothing() async throws {
    try await withFixture { fx in
        let rule = pathRule("missing", ["~/Library/Caches/does-not-exist", "/no/such/place/*"])
        #expect(try await RuleMatcher.match(rule, context: fx.context).isEmpty)
        let report = try await RuleMatcher.matchAll(RuleLibrary(version: "1.0.0", rules: [rule]), context: fx.context)
        #expect(report.results.isEmpty)
        #expect(report.errors.isEmpty)
    }
}

@Test func symlinkIsNeverMatched() async throws {
    try await withFixture { fx in
        let link = try await RuleMatcher.match(pathRule("link", ["~/Desktop/link-to-documents"]), context: fx.context)
        #expect(link.isEmpty)
        // Not descended into either.
        let through = try await RuleMatcher.match(pathRule("through", ["~/Desktop/link-to-documents/*"]), context: fx.context)
        #expect(through.isEmpty)
    }
}

@Test func linksIntoAnOutsideStoreAreShared() async throws {
    try await withFixture { fx in
        // All 30 files are also linked from the pnpm store outside the match: removing it alone frees nothing.
        let results = try await RuleMatcher.match(
            pathRule("pnpm-app", ["~/Desktop/projects/pnpm-app/node_modules"]), context: fx.context)
        let result = try #require(results.first)
        #expect(results.count == 1)
        #expect(result.allocatedSize == 0)
        #expect(result.sharedElsewhereBytes == 30 * 128 * KB)
        #expect(result.fileCount == 30)
    }
}

@Test func minSizeDropsSmallResults() async throws {
    try await withFixture { fx in
        let rule = pathRule("npm", ["~/.npm/_cacache"], minSize: 5_242_881)
        let dropped = try await RuleMatcher.match(rule, context: fx.context)
        #expect(dropped.isEmpty)
        let exact = pathRule("npm", ["~/.npm/_cacache"], minSize: 5_242_880)
        let kept = try await RuleMatcher.match(exact, context: fx.context)
        #expect(kept.count == 1)
    }
}

// MARK: - Filetype matcher

@Test func filetypeOldInstallers() async throws {
    try await withFixture { fx in
        let rule = filetypeRule("old-installers", ["~/Downloads"], ["dmg", "pkg", "zip"], olderThanDays: 30)
        let results = try await RuleMatcher.match(rule, context: fx.context)
        #expect(Set(results.map(\.path)) == [fx.path("Downloads/Old-Installer.dmg"), fx.path("Downloads/Setup.pkg")])
        #expect(results.allSatisfy { $0.kind == .file && $0.fileCount == 1 && $0.newestModification != nil })
        let dmg = try #require(results.first { $0.path.hasSuffix("Old-Installer.dmg") })
        #expect(dmg.allocatedSize == 2 * 1024 * KB)
    }
}

@Test func filetypeLargeOldFilesOfAnyExtension() async throws {
    try await withFixture { fx in
        let rule = filetypeRule("large", ["~/Downloads"], [], olderThanDays: 90, minFileSize: 3_000_000)
        let results = try await RuleMatcher.match(rule, context: fx.context)
        #expect(results.map(\.path) == [fx.path("Downloads/screen-recording.mov")])
    }
}

@Test func filetypeExtensionIgnoresCase() async throws {
    try await withFixture { fx in
        try fx.oldFile("Downloads/LOUD.DMG", daysOld: 40)
        let results = try await RuleMatcher.match(filetypeRule("dmg", ["~/Downloads"], ["dmg"], olderThanDays: 30), context: fx.context)
        #expect(results.map(\.path).contains(fx.path("Downloads/LOUD.DMG")))
    }
}

@Test func filetypeDepthAndBundles() async throws {
    try await withFixture { fx in
        try fx.oldFile("Downloads/a/two-levels.dmg")
        try fx.oldFile("Downloads/a/b/three-levels.dmg")
        try fx.oldFile("Downloads/a/b/c/four-levels.dmg")
        try fx.oldFile("Downloads/Some.app/inside.dmg")
        try fx.oldFile("Downloads/.hidden.dmg")
        let paths = Set(try await RuleMatcher.match(filetypeRule("dmg", ["~/Downloads"], ["dmg"], olderThanDays: 30),
                                                    context: fx.context).map(\.path))
        #expect(paths.contains(fx.path("Downloads/a/two-levels.dmg")))
        #expect(paths.contains(fx.path("Downloads/a/b/three-levels.dmg")))
        #expect(!paths.contains(fx.path("Downloads/a/b/c/four-levels.dmg")))
        #expect(!paths.contains(fx.path("Downloads/Some.app/inside.dmg")))
        #expect(!paths.contains(fx.path("Downloads/.hidden.dmg")))
    }
}

// MARK: - Engine

@Test func matchAllSortsAndListsUnsupported() async throws {
    try await withFixture { fx in
        let library = try libraryResource("valid-library")
        let seen = SeenRules()
        let report = try await RuleMatcher.matchAll(library, context: fx.context) { seen.add($0) }
        #expect(report.unsupportedRuleIds.isEmpty)
        #expect(report.errors.isEmpty)
        #expect(Set(report.results.map(\.ruleId)) == ["node-modules", "old-installers", "maxon-leftovers", "chrome-cache"])
        #expect(report.results.count == 8)
        let sizes = report.results.map(\.allocatedSize)
        #expect(sizes == sizes.sorted(by: >))
        #expect(report.results.first?.path == fx.path("Desktop/projects/old-web/node_modules"))
        #expect(seen.ids == ["npm-cache", "node-modules", "old-installers", "maxon-leftovers", "chrome-cache", "docker-data"])
        #expect(report.duration >= 0)
    }
}

@Test func overlappingRulesAreReported() async throws {
    try await withFixture { fx in
        let library = RuleLibrary(version: "1.0.0", rules: [
            pathRule("caches", ["~/Library/Caches"]),
            pathRule("homebrew", ["~/Library/Caches/Homebrew"]),
        ])
        let report = try await RuleMatcher.matchAll(library, context: fx.context)
        #expect(report.results.count == 2)
        #expect(report.overlaps == [MatchOverlap(outerRuleId: "caches", outerPath: fx.path("Library/Caches"),
                                                 innerRuleId: "homebrew", innerPath: fx.path("Library/Caches/Homebrew"))])
    }
}

@Test func failingRuleDoesNotStopTheRun() async throws {
    struct ExpansionFailed: Error, CustomStringConvertible {
        var description: String { "simulated expansion failure" }
    }
    try await withFixture { fx in
        let library = RuleLibrary(version: "1.0.0", rules: [
            pathRule("broken", ["~/boom"]),
            pathRule("npm", ["~/.npm/_cacache"]),
        ])
        let report = try await RuleMatcher.matchAll(library, context: fx.context, progress: nil) { patterns, home in
            if patterns.contains("~/boom") { throw ExpansionFailed() }
            return try RuleMatcher.defaultExpander(patterns, home)
        }
        #expect(report.errors == [RuleError(ruleId: "broken", message: "simulated expansion failure")])
        #expect(report.results.map(\.ruleId) == ["npm"])
    }
}

@Test func matchingChangesNothingOnDisk() async throws {
    try await withFixture { fx in
        let before = try snapshot(fx.root)
        let library = RuleLibrary(version: "1.0.0", rules: [
            pathRule("everything", ["~/*", "~/.*"]),
            pathRule("deep", ["~/**/node_modules", "~/Library/Locked"]),
            filetypeRule("downloads", ["~/Downloads", "~/Desktop"], []),
        ])
        let report = try await RuleMatcher.matchAll(library, context: fx.context)
        #expect(!report.results.isEmpty)
        #expect(report.results.contains { $0.path == fx.path("Library/Locked") && !$0.fullyReadable })
        #expect(try snapshot(fx.root) == before)
    }
}

@Test func globComponentMatching() {
    #expect(Glob.matches(name: "abc.asset", pattern: "*.asset"))
    #expect(!Glob.matches(name: "abc.assets", pattern: "*.asset"))
    #expect(Glob.matches(name: "a", pattern: "?"))
    #expect(!Glob.matches(name: "ab", pattern: "?"))
    #expect(Glob.matches(name: "Default", pattern: "D*t"))
    #expect(!Glob.matches(name: ".npm", pattern: "*"))
    #expect(!Glob.matches(name: ".npm", pattern: "?npm"))
    #expect(Glob.matches(name: ".npm", pattern: ".*"))
    #expect(Glob.matches(name: "x", pattern: "**"))
}

// MARK: - Helpers

final class SeenRules: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ id: String) { lock.withLock { list.append(id) } }
    var ids: [String] { lock.withLock { list } }
}

struct Entry: Equatable {
    var size: Int64
    var modified: timespec
    var mode: mode_t

    static func == (a: Entry, b: Entry) -> Bool {
        a.size == b.size && a.mode == b.mode
            && a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec
    }
}

/// Size, modification date and mode of every entry under `root`, without following symlinks.
func snapshot(_ root: URL) throws -> [String: Entry] {
    var entries: [String: Entry] = [:]
    func visit(_ path: String) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return }
        entries[path] = Entry(size: Int64(st.st_size), modified: st.st_mtimespec, mode: st.st_mode)
        guard (st.st_mode & S_IFMT) == S_IFDIR,
              let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return }
        for name in names { visit(path + "/" + name) }
    }
    visit(root.path)
    #expect(entries.count > 100)
    return entries
}
