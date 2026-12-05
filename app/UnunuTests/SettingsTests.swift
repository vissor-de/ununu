// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuRules
import UnunuScan

// Settings: the store on a throwaway UserDefaults suite, the scan filters, the stale marking and the rules texts.

private func freshDefaults() -> UserDefaults {
    let name = "ununu-settings-test-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

private let home = "/Users/me"

@MainActor
@Test func defaultsKeepOnlyExistingProjectFolders() {
    let existing: Set<String> = ["/Users/me/Desktop", "/Users/me/Developer", "/Users/me/Code"]
    let store = SettingsStore(defaults: freshDefaults(), home: home, folderExists: { existing.contains($0) })
    #expect(store.projectFolders == ["/Users/me/Desktop", "/Users/me/Developer", "/Users/me/Code"])
    #expect(store.staleDays == 14)
    #expect(store.excludedFolders.isEmpty)
    #expect(store.appearance == .automatic)
    #expect(store.checkAppUpdates)
    #expect(store.lastTab == .general)
    #expect(store.display("/Users/me/Desktop") == "~/Desktop")
    #expect(store.display("/Volumes/Work") == "/Volumes/Work")
}

@MainActor
@Test func addAndRemoveFoldersPersist() {
    let defaults = freshDefaults()
    let store = SettingsStore(defaults: defaults, home: home, folderExists: { $0 == "/Users/me/Desktop" })
    store.addProjectFolder("/Users/me/Work/")
    store.addProjectFolder("/Users/me/Work")
    #expect(store.projectFolders == ["/Users/me/Desktop", "/Users/me/Work"], "normalized, no duplicates")
    store.removeProjectFolder("/Users/me/Desktop")
    store.removeProjectFolder("/Users/me/Work")
    #expect(store.projectFolders.isEmpty, "removing the last folder is allowed")
    store.addExcludedFolder("/Users/me/Desktop/sample-app")
    store.staleDays = 30
    store.lastTab = .scanning
    store.appearance = .dark

    // A new store reads what was stored, not the defaults.
    let again = SettingsStore(defaults: defaults, home: home, folderExists: { _ in true })
    #expect(again.projectFolders.isEmpty)
    #expect(again.excludedFolders == ["/Users/me/Desktop/sample-app"])
    #expect(again.staleDays == 30)
    #expect(again.lastTab == .scanning)
    #expect(again.appearance == .dark)
    #expect(again.scanSettings.projectRoots.isEmpty)
    again.removeExcludedFolder("/Users/me/Desktop/sample-app")
    #expect(again.excludedFolders.isEmpty)
}

@MainActor
@Test func scanningChangesMarkResultsStale() {
    let store = SettingsStore(defaults: freshDefaults(), home: home, folderExists: { _ in false })
    var marks = 0
    store.onScanSettingsChanged = { marks += 1 }
    store.addProjectFolder("/Users/me/Work")
    #expect(marks == 1)
    store.removeProjectFolder("/Users/me/Work")
    #expect(marks == 2)
    // The age setting applies to the last scan at once, so it asks for no new scan.
    store.staleDays = 7
    #expect(marks == 2)
    store.addExcludedFolder("/Users/me/Desktop/sample-app")
    #expect(marks == 3)
    store.removeExcludedFolder("/Users/me/Desktop/sample-app")
    #expect(marks == 4)
    store.appearance = .light
    store.checkAppUpdates = false
    store.lastTab = .about
    #expect(marks == 4, "General and the tab choice do not touch the scan")
}

@Test func excludedPathFilter() {
    let excluded = ["/Users/me/Desktop/sample-app"]
    #expect(ScanSettings.isExcluded("/Users/me/Desktop/sample-app", by: excluded), "equal")
    #expect(ScanSettings.isExcluded("/Users/me/Desktop/sample-app/node_modules", by: excluded), "inside")
    #expect(!ScanSettings.isExcluded("/Users/me/Desktop/sample-app2", by: excluded), "sibling with the same prefix")
    #expect(!ScanSettings.isExcluded("/Users/me/Desktop/sample-app2/node_modules", by: excluded))
    #expect(!ScanSettings.isExcluded("/Users/me/Desktop", by: excluded), "the parent")

    let settings = ScanSettings(projectRoots: [], staleDays: 14, excludedPaths: excluded)
    func result(_ path: String) -> RuleMatchResult {
        RuleMatchResult(ruleId: "r", path: path, kind: .folder, allocatedSize: 1, fileCount: 1, newestModification: nil,
                        fullyReadable: true)
    }
    let kept = settings.keep([result("/Users/me/Desktop/sample-app"), result("/Users/me/Desktop/sample-app/a/node_modules"),
                              result("/Users/me/Desktop/sample-app2/node_modules"), result("/Users/me/Library/Caches/x")])
    #expect(kept.map(\.path) == ["/Users/me/Desktop/sample-app2/node_modules", "/Users/me/Library/Caches/x"])
}

@Test func staleThresholdReachesProjectRules() {
    func rule(_ id: String, _ match: RuleMatch, stale: Int) -> Rule {
        Rule(id: id, name: id, category: .developer, explain: "", after: "", safety: .rebuildable, stage: 1, source: "",
             inUse: InUse(staleDays: stale), match: match, action: RuleAction(preferred: .delete))
    }
    let library = RuleLibrary(version: "1.0.0", rules: [
        rule("node", .dirname(DirnameMatch(names: ["node_modules"])), stale: 14),
        rule("venv", .dirname(DirnameMatch(names: [".venv"])), stale: 30),
        rule("derived", .path(PathMatch(paths: ["~/Library/Developer/Xcode/DerivedData"])), stale: 7),
        rule("plain", .dirname(DirnameMatch(names: ["dist"])), stale: 0),
    ])
    func days(_ choice: Int) -> [Int] {
        ScanSettings(projectRoots: [], staleDays: choice, excludedPaths: []).apply(to: library).rules.map(\.inUse.staleDays)
    }
    #expect(days(7) == [7, 30, 7, 0])
    #expect(days(14) == [14, 30, 7, 0])
    #expect(days(30) == [30, 30, 7, 0])
    #expect(days(3) == [3, 30, 7, 0])
    #expect(days(60) == [60, 60, 7, 0])
    let context = ScanSettings(projectRoots: ["/Users/me/Work"], staleDays: 14, excludedPaths: []).context()
    #expect(context.projectRoots == ["/Users/me/Work"])
}

@Test func rulesCheckTexts() {
    #expect(RulesInfo.text(for: .upToDate(version: "1.2.0"), ruleCount: 67) == "Up to date")
    #expect(RulesInfo.text(for: .updated(version: "1.3.0"), ruleCount: 71) == "Updated to 1.3.0, 71 rules")
    #expect(RulesInfo.text(for: .rejected("Signature did not match"), ruleCount: 67)
            == "The update was not signed correctly, so it was ignored")
    #expect(RulesInfo.text(for: .failed("Error Domain=NSURLErrorDomain Code=-1009"), ruleCount: 67) == "Could not reach ununu.app")
    #expect(RulesInfo.text(for: .failed("rules.json: HTTP 404"), ruleCount: 67) == "Could not reach ununu.app")
    #expect(RulesInfo.text(for: .rejected("Needs a newer Ununu"), ruleCount: 67)
            == "The update needs a newer version of Ununu, so it was ignored")
    #expect(RulesInfo.text(for: .disabledNoTrustedKey, ruleCount: 67) == "Rule updates are not turned on in this version of Ununu")
    for outcome: UpdateOutcome in [.upToDate(version: "1"), .updated(version: "2"), .rejected("x"), .failed("y"), .disabledNoTrustedKey] {
        #expect(!RulesInfo.text(for: outcome, ruleCount: 1).contains("\u{2014}"))
    }
}

@MainActor
@Test func rulesUpdateMarksResultsStale() async {
    let updated = RulesInfo(makeUpdater: { nil }, check: { _ in .updated(version: "1.3.0") })
    var marks = 0
    updated.onUpdated = { marks += 1 }
    await updated.checkNow()
    #expect(marks == 1, "an update marks the scan results stale")
    #expect(!updated.checking)

    for outcome: UpdateOutcome in [.upToDate(version: "1.2.0"), .failed("offline"), .rejected("Signature did not match")] {
        let other = RulesInfo(makeUpdater: { nil }, check: { _ in outcome })
        var otherMarks = 0
        other.onUpdated = { otherMarks += 1 }
        await other.checkNow()
        #expect(otherMarks == 0)
        #expect(other.resultText == RulesInfo.text(for: outcome, ruleCount: 0))
    }
}

@MainActor
@Test func ageOptionsDefaultAndMigration() {
    #expect(SettingsStore.staleDayChoices == [3, 7, 14, 30, 60])
    #expect(SettingsStore.defaultStaleDays == 14)
    #expect(SettingsStore(defaults: freshDefaults(), home: home, folderExists: { _ in false }).staleDays == 14)
    // Stored values from earlier versions move to the nearest choice, the longer one on a tie.
    let cases: [(stored: Int, expected: Int)] = [(7, 7), (14, 14), (30, 30), (1, 3), (5, 7), (21, 14), (45, 60),
                                                 (90, 60), (0, 14), (-3, 14)]
    for (stored, expected) in cases {
        let defaults = freshDefaults()
        defaults.set(stored, forKey: SettingsStore.Key.staleDays)
        let store = SettingsStore(defaults: defaults, home: home, folderExists: { _ in false })
        #expect(store.staleDays == expected, "stored \(stored)")
        if stored > 0 { #expect(defaults.integer(forKey: SettingsStore.Key.staleDays) == expected, "written back") }
    }
    let defaults = freshDefaults()
    let store = SettingsStore(defaults: defaults, home: home, folderExists: { _ in false })
    store.staleDays = 60
    #expect(SettingsStore(defaults: defaults, home: home, folderExists: { _ in false }).staleDays == 60)
}
