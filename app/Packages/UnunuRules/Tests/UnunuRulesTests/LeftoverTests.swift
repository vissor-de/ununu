// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
@testable import UnunuRules

// The leftover matcher. Fixture helpers are in MatcherTests.swift.

private func leftoverRule(_ id: String, prefixes: [String] = [], folders: [String] = [], apps: [String] = [],
                          generic: Bool = false) -> Rule {
    Rule(id: id, name: id, category: .leftovers, explain: "e", after: "a", safety: .review, stage: 4, source: "s",
         match: .leftover(LeftoverMatch(bundleIdPrefixes: prefixes, folderNames: folders, appNames: apps, generic: generic)),
         action: RuleAction(fallback: .trash))
}

private let testLibrary = RuleLibrary(version: "1.0.0", neverLeftover: ["Autodesk"], rules: [
    leftoverRule("maxon-leftovers", prefixes: ["com.maxon", "com.redshift3d"], folders: ["Maxon", "Redshift"],
                 apps: ["Cinema 4D", "Maxon App", "Redshift"]),
    leftoverRule("figma-leftovers", prefixes: ["com.figma"], folders: ["Figma"], apps: ["Figma"]),
    leftoverRule("generic-leftovers", generic: true),
])

private func run(_ fx: Fixture, isAppRegistered: (@Sendable (String) -> Bool)? = nil) async throws -> MatchReport {
    var context = fx.context
    context.isAppRegistered = isAppRegistered
    let report = try await RuleMatcher.matchAll(testLibrary, context: context)
    #expect(report.errors.isEmpty)
    #expect(report.unsupportedRuleIds.isEmpty)
    return report
}

private func results(_ report: MatchReport, rule: String) -> [String: RuleMatchResult] {
    Dictionary(report.results.filter { $0.ruleId == rule }.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
}

private func makeFolder(_ path: String, bytes: Int = 64 * 1024) throws {
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    try Data(count: bytes).write(to: URL(fileURLWithPath: path + "/data.bin"))
}

private func makeFile(_ path: String) throws {
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(count: 4096).write(to: URL(fileURLWithPath: path))
}

@Test func maxonLeftoversAreFound() async throws {
    try await withFixture { fx in
        let maxon = results(try await run(fx), rule: "maxon-leftovers")
        let expected = [
            "Library/Application Support/Maxon": "Maxon",
            "Library/Application Support/Redshift": "Redshift",
            "Library/Preferences/com.maxon.cinema4d.plist": "com.maxon",
            "Library/Caches/com.redshift3d.redshift": "com.redshift3d",
        ]
        #expect(Set(maxon.keys) == Set(expected.keys.map(fx.path)))
        for (relative, name) in expected {
            let result = try #require(maxon[fx.path(relative)])
            #expect(result.matchedName == name)
            #expect(!result.requiresAdmin)
            #expect(result.fullyReadable)
            #expect(result.allocatedSize > 0)
        }
        #expect(maxon[fx.path("Library/Preferences/com.maxon.cinema4d.plist")]?.kind == .file)
        #expect(maxon[fx.path("Library/Application Support/Maxon")]?.allocatedSize == Int64(10 * 256 * 1024))
    }
}

@Test func installedFigmaIsNotALeftover() async throws {
    try await withFixture { fx in
        let report = try await run(fx)
        #expect(!report.results.contains { $0.path == fx.path("Library/Application Support/Figma") })
        #expect(results(report, rule: "figma-leftovers").isEmpty)
    }
}

@Test func removedFigmaLeavesALeftover() async throws {
    try await withFixture { fx in
        try FileManager.default.removeItem(atPath: fx.path("Applications/Figma.app"))
        let figma = results(try await run(fx), rule: "figma-leftovers")
        #expect(figma[fx.path("Library/Application Support/Figma")]?.matchedName == "Figma")
    }
}

@Test func neverLeftoverIsNeverReported() async throws {
    try await withFixture { fx in
        let report = try await run(fx)
        #expect(!report.results.contains { $0.path.contains("/Autodesk") })
    }
}

@Test func genericSkipsVendorMatches() async throws {
    try await withFixture { fx in
        let report = try await run(fx)
        let redshift = report.results.filter { $0.path == fx.path("Library/Caches/com.redshift3d.redshift") }
        #expect(redshift.map(\.ruleId) == ["maxon-leftovers"])
    }
}

@Test func genericFindsUnknownVendors() async throws {
    try await withFixture { fx in
        try makeFolder(fx.path("Library/Caches/com.oldvendor.tool"))
        try makeFile(fx.path("Library/Preferences/com.oldvendor.tool.plist"))
        try makeFolder(fx.path("Library/Caches/com.apple.something"))
        let report = try await run(fx)
        let generic = results(report, rule: "generic-leftovers")
        let cache = try #require(generic[fx.path("Library/Caches/com.oldvendor.tool")])
        let prefs = try #require(generic[fx.path("Library/Preferences/com.oldvendor.tool.plist")])
        #expect(cache.matchedName == "com.oldvendor" && prefs.matchedName == "com.oldvendor")
        #expect(cache.allocatedSize == 64 * 1024)
        #expect(cache.kind == .folder && prefs.kind == .file)
        #expect(!report.results.contains { $0.path.hasSuffix("com.apple.something") })
    }
}

@Test func installedVendorProtectsHelpers() async throws {
    try await withFixture { fx in
        try makeFolder(fx.path("Library/Caches/com.figma.agent"))
        let report = try await run(fx)
        #expect(!report.results.contains { $0.path == fx.path("Library/Caches/com.figma.agent") })
    }
}

@Test func groupContainerNamesAreNormalised() async throws {
    try await withFixture { fx in
        try makeFolder(fx.path("Library/Group Containers/ABCDE12345.group.com.oldvendor.shared"))
        #expect(LeftoverMatcher.normalize("ABCDE12345.group.com.oldvendor.shared", groupContainer: true) == "com.oldvendor.shared")
        let generic = results(try await run(fx), rule: "generic-leftovers")
        #expect(generic[fx.path("Library/Group Containers/ABCDE12345.group.com.oldvendor.shared")]?.matchedName == "com.oldvendor")
    }
}

@Test func savedStateIsALeftover() async throws {
    try await withFixture { fx in
        try makeFolder(fx.path("Library/Saved Application State/com.oldvendor.tool.savedState"))
        let generic = results(try await run(fx), rule: "generic-leftovers")
        #expect(generic[fx.path("Library/Saved Application State/com.oldvendor.tool.savedState")]?.matchedName == "com.oldvendor")
    }
}

@Test func prefixesMatchWholeComponents() async throws {
    try await withFixture { fx in
        try makeFolder(fx.path("Library/Caches/com.maxonite.app"))
        let report = try await run(fx)
        let path = fx.path("Library/Caches/com.maxonite.app")
        #expect(results(report, rule: "maxon-leftovers")[path] == nil)
        #expect(results(report, rule: "generic-leftovers")[path]?.matchedName == "com.maxonite")
        #expect(LeftoverMatcher.hasComponentPrefix("com.maxon.cinema4d", "com.maxon"))
        #expect(LeftoverMatcher.hasComponentPrefix("com.maxon", "com.maxon"))
        #expect(!LeftoverMatcher.hasComponentPrefix("com.maxonite", "com.maxon"))
    }
}

@Test func launchServicesRegistrationProtects() async throws {
    try await withFixture { fx in
        try makeFolder(fx.path("Library/Caches/com.oldvendor.tool"))
        try makeFolder(fx.path("Library/Caches/com.othervendor.tool"))
        let report = try await run(fx) { $0 == "com.oldvendor.tool" }
        #expect(!report.results.contains { $0.path == fx.path("Library/Caches/com.oldvendor.tool") })
        #expect(report.results.contains { $0.path == fx.path("Library/Caches/com.othervendor.tool") })
    }
}

@Test func systemLibraryLeftoverNeedsAdmin() async throws {
    try await withFixture { fx in
        let support = fx.rootPath + "/Library/Application Support"
        try makeFolder(support + "/Redshift", bytes: 1024 * 1024)
        let writable = try await run(fx)
        let before = try #require(results(writable, rule: "maxon-leftovers")[support + "/Redshift"])
        #expect(before.matchedName == "Redshift")
        #expect(before.allocatedSize == 1024 * 1024)
        #expect(!before.requiresAdmin)

        #expect(chmod(support, 0o555) == 0)
        defer { chmod(support, 0o755) }
        let locked = try await run(fx)
        #expect(results(locked, rule: "maxon-leftovers")[support + "/Redshift"]?.requiresAdmin == true)
        #expect(results(locked, rule: "maxon-leftovers")[fx.path("Library/Application Support/Redshift")]?.requiresAdmin == false)
    }
}

@Test func symlinksAreNeverLeftovers() async throws {
    try await withFixture { fx in
        try FileManager.default.createSymbolicLink(atPath: fx.path("Library/Caches/com.oldvendor.link"),
                                                   withDestinationPath: "../Logs")
        let report = try await run(fx)
        #expect(!report.results.contains { $0.path.hasSuffix("com.oldvendor.link") })
    }
}

@Test func leftoverRuleValidation() throws {
    func library(_ match: String) -> Data {
        Data("""
        {"version": "1.0.0", "neverLeftover": [], "rules": [{"id": "x", "name": "x", "category": "leftovers",
          "explain": "e", "after": "a", "safety": "review", "stage": 4, "source": "s",
          "match": \(match), "action": {"fallback": {"type": "trash"}}}]}
        """.utf8)
    }
    #expect(throws: RuleLibraryError.self) {
        try RuleLoader.load(data: library(#"{"type": "leftover", "bundleIdPrefixes": [], "generic": false}"#), appVersion: "1.0.0")
    }
    #expect(throws: RuleLibraryError.self) {
        try RuleLoader.load(data: library(#"{"type": "leftover"}"#), appVersion: "1.0.0")
    }
    let generic = try RuleLoader.load(data: library(#"{"type": "leftover", "generic": true}"#), appVersion: "1.0.0")
    #expect(generic.library.rules.first?.match == .leftover(LeftoverMatch(generic: true)))
}

@Test func leftoverMatchingChangesNothingOnDisk() async throws {
    try await withFixture { fx in
        try makeFolder(fx.path("Library/Caches/com.oldvendor.tool"))
        try makeFolder(fx.rootPath + "/Library/Application Support/Redshift")
        let before = try snapshot(fx.root)
        let report = try await run(fx)
        #expect(report.results.count >= 6)
        #expect(try snapshot(fx.root) == before)
    }
}

/// An iPhone or iPad app on a Mac is a wrapper: its bundle id is only in Wrapper/<Name>.app/Info.plist.
@Test func iOSWrapperAppProtectsItsSupportFiles() async throws {
    try await withFixture { fx in
        let inner = fx.path("Applications/Paper.app/Wrapper/Paper.app")
        try FileManager.default.createDirectory(atPath: inner, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.paperco.paper", "CFBundleName": "Paper"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: inner + "/Info.plist"))
        try FileManager.default.createSymbolicLink(atPath: fx.path("Applications/Paper.app/WrappedBundle"),
                                                   withDestinationPath: "Wrapper/Paper.app")
        try makeFolder(fx.path("Library/Containers/com.paperco.paper"))
        let report = try await run(fx)
        #expect(!report.results.contains { $0.path == fx.path("Library/Containers/com.paperco.paper") })

        // Without the wrapper app, the same container is a leftover.
        try FileManager.default.removeItem(atPath: fx.path("Applications/Paper.app"))
        let after = results(try await run(fx), rule: "generic-leftovers")
        #expect(after[fx.path("Library/Containers/com.paperco.paper")] != nil)
    }
}
