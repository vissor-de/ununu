// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules

/// What the Scanning tab decides, as a plain value the scan reads off the main actor. Built by SettingsStore.
struct ScanSettings: Sendable, Equatable {
    /// The stale threshold of rules at the project default reads the user's choice.
    fileprivate static let projectDefaultStaleDays = 14

    /// Absolute folders searched for code projects. Empty means no projects are found.
    var projectRoots: [String]
    /// One of SettingsStore.staleDayChoices.
    var staleDays: Int
    /// Absolute folders that are never offered for cleaning or listed in Large files.
    var excludedPaths: [String]

    /// True when `path` is one of `excluded` or inside one. Whole components only: ~/Desktop/sample-app2 is not inside
    /// ~/Desktop/sample-app.
    static func isExcluded(_ path: String, by excluded: [String]) -> Bool {
        excluded.contains { folder in path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") }
    }

    /// Drops every match inside or equal to an excluded folder, before it reaches the app.
    func keep(_ results: [RuleMatchResult]) -> [RuleMatchResult] {
        guard !excludedPaths.isEmpty else { return results }
        return results.filter { !Self.isExcluded($0.path, by: excludedPaths) }
    }

    /// The match context: the project folders through MatchContext's existing projectRoots option.
    func context(now: Date = Date()) -> MatchContext {
        MatchContext(now: now, projectRoots: projectRoots)
    }

    /// The library with the user's stale threshold, through each rule's existing inUse.staleDays: project rules
    /// (dirname) at the project default of 14 days take the user's value; a project rule with its own longer
    /// threshold (Python environments, 30 days) keeps it unless the user's is longer still.
    func apply(to library: RuleLibrary) -> RuleLibrary {
        var library = library
        for index in library.rules.indices {
            library.rules[index].inUse.staleDays = Self.effectiveStaleDays(library.rules[index], choice: staleDays)
        }
        return library
    }

    /// The age limit `rule` uses with the user's choice: a project rule (dirname) at the project default of 14 days
    /// takes the choice, one with its own longer limit keeps it unless the choice is longer still; other rules and
    /// rules without a limit keep their own. `rule` is the rule as the library has it.
    static func effectiveStaleDays(_ rule: Rule, choice: Int) -> Int {
        let own = rule.inUse.staleDays
        guard rule.match.kind == .dirname, own > 0 else { return own }
        return own == projectDefaultStaleDays ? choice : max(own, choice)
    }
}
