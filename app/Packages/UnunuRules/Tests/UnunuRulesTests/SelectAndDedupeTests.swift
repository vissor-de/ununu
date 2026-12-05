// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
@testable import UnunuRules
import UnunuFixtures

@Test func selectNewestAndAllButNewest() async throws {
    try await withFixture { fx in
        for version in ["v3", "v10", "v11"] {
            try fx.oldFile("Library/versioned-store/\(version)/blob")
        }
        func found(_ select: PathSelect) async throws -> [String] {
            let rule = Rule(id: "s", name: "s", category: .developer, explain: "e", after: "a", safety: .safe, stage: 2,
                            source: "s", match: .path(PathMatch(paths: ["~/Library/versioned-store/*"], select: select)),
                            action: RuleAction(fallback: .trash))
            let report = try await RuleMatcher.matchAll(RuleLibrary(version: "1.0.0", rules: [rule]), context: fx.context)
            return report.results.map { ($0.path as NSString).lastPathComponent }.sorted()
        }
        #expect(try await found(.newest) == ["v11"])
        #expect(try await found(.allButNewest) == ["v10", "v3"])
        #expect(try await found(.all) == ["v10", "v11", "v3"])
    }
}

@Test func newerOrdering() {
    #expect(PathMatch.isNewer("v11", than: "v10"))
    #expect(PathMatch.isNewer("v10", than: "v3"))
    #expect(PathMatch.isNewer("b", than: "a"))
    #expect(!PathMatch.isNewer("3.0", than: "10.0"))
    // Only one name has digits: by name.
    #expect(PathMatch.isNewer("v3", than: "store"))
}

@Test func selectLoadsAndIsChecked() throws {
    func rules(_ select: String) -> Data {
        Data("""
        {"version":"1.0.0","rules":[{"id":"r","name":"R","category":"developer","explain":"e","after":"a","safety":"safe",
         "stage":2,"source":"s","match":{"type":"path","paths":["~/x/*"],"select":"\(select)"},
         "action":{"preferred":{"type":"trash"}}}]}
        """.utf8)
    }
    let loaded = try RuleLoader.load(data: rules("allButNewest"), appVersion: "1.0.0")
    #expect(loaded.library.rules.first?.match == .path(PathMatch(paths: ["~/x/*"], select: .allButNewest)))
    #expect(throws: RuleLibraryError.self) { try RuleLoader.load(data: rules("oldest"), appVersion: "1.0.0") }
}

@Test func bundleIdWildcard() throws {
    let inUse = InUse(bundleIds: ["com.adobe.PremierePro.*", "com.figma.Desktop"])
    #expect(inUse.matchesBundleId("com.adobe.PremierePro.25"))
    #expect(!inUse.matchesBundleId("com.adobe.PremierePros.25"))
    #expect(!inUse.matchesBundleId("com.adobe.PremierePro"))
    #expect(inUse.matchesBundleId("com.figma.Desktop"))
    #expect(!inUse.matchesBundleId("com.figma.Desktop.helper"))

    func rules(_ bundleId: String) -> Data {
        Data("""
        {"version":"1.0.0","rules":[{"id":"r","name":"R","category":"apps","explain":"e","after":"a","safety":"safe",
         "stage":3,"source":"s","inUse":{"bundleIds":["\(bundleId)"]},"match":{"type":"path","paths":["~/x"]},
         "action":{"preferred":{"type":"trash"}}}]}
        """.utf8)
    }
    #expect(try RuleLoader.load(data: rules("com.adobe.ame.*"), appVersion: "1.0.0").library.rules.count == 1)
    for bad in ["com.*.ame", "com.adobe*", "*", "com.adobe.*.*"] {
        #expect(throws: RuleLibraryError.self, "\(bad)") { try RuleLoader.load(data: rules(bad), appVersion: "1.0.0") }
    }
}

@Test func onePerPathFirstRuleWins() async throws {
    try await withFixture { fx in
        try fx.oldFile("Downloads/both.zip", daysOld: 70)
        let library = RuleLibrary(version: "1.0.0", rules: [
            filetypeRule("first", ["~/Downloads"], ["zip"], olderThanDays: 30),
            filetypeRule("second", ["~/Downloads"], [], olderThanDays: 30),
        ])
        let report = try await RuleMatcher.matchAll(library, context: fx.context)
        let zip = fx.path("Downloads/both.zip")
        #expect(report.results.filter { $0.path == zip }.map(\.ruleId) == ["first"])
        #expect(report.overlaps.filter { $0.innerPath == zip }
            == [MatchOverlap(outerRuleId: "first", outerPath: zip, innerRuleId: "second", innerPath: zip)])
    }
}
