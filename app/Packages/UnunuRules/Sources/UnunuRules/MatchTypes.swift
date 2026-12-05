// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

// What the path and filetype matchers find. The matcher only reports: in-use state, staleDays and the
// deny list are applied later by UnunuSafety.

public enum MatchItemKind: String, Codable, Sendable {
    case folder, file
}

public struct RuleMatchResult: Codable, Sendable, Equatable {
    public var ruleId: String
    /// Absolute and standardized.
    public var path: String
    public var kind: MatchItemKind
    /// Allocated bytes that removing this match would free. For a folder, hard links inside are counted once, and
    /// files that are also linked from outside the folder are not counted here (see sharedElsewhereBytes).
    public var allocatedSize: Int64
    /// Bytes inside a folder that are hard links counted at another location, inside or outside the folder.
    /// Removing the folder alone does not free them.
    public var sharedElsewhereBytes: Int64
    public var fileCount: Int
    public var newestModification: Date?
    /// False when the folder or something below it could not be read.
    public var fullyReadable: Bool
    /// For dirname results: the folder the match sits in (the project). Nil for path and filetype results.
    public var projectPath: String?
    /// Newest modification of anything in the project, including the match itself.
    public var projectNewestModification: Date?
    /// True when the current user cannot write to the folder holding the result (access(2) with W_OK).
    public var requiresAdmin: Bool
    /// For leftovers: the vendor id or folder name that matched, such as "com.maxon" or "Redshift".
    public var matchedName: String?

    public init(ruleId: String, path: String, kind: MatchItemKind, allocatedSize: Int64, sharedElsewhereBytes: Int64 = 0,
                fileCount: Int, newestModification: Date?, fullyReadable: Bool,
                projectPath: String? = nil, projectNewestModification: Date? = nil,
                requiresAdmin: Bool = false, matchedName: String? = nil) {
        self.ruleId = ruleId
        self.path = path
        self.kind = kind
        self.allocatedSize = allocatedSize
        self.sharedElsewhereBytes = sharedElsewhereBytes
        self.fileCount = fileCount
        self.newestModification = newestModification
        self.fullyReadable = fullyReadable
        self.projectPath = projectPath
        self.projectNewestModification = projectNewestModification
        self.requiresAdmin = requiresAdmin
        self.matchedName = matchedName
    }

    /// A fact for UnunuSafety's in-use check, never a filter in the matcher. `staleDays` 0 is always stale. Otherwise the match and
    /// its project (when there is one) must both be unchanged for at least `staleDays` days. A missing date is not stale.
    public func isStale(staleDays: Int, now: Date) -> Bool {
        guard staleDays > 0 else { return true }
        let cutoff = now.addingTimeInterval(-Double(staleDays) * 86_400)
        guard let newest = newestModification, newest <= cutoff else { return false }
        if projectPath != nil || projectNewestModification != nil {
            guard let project = projectNewestModification, project <= cutoff else { return false }
        }
        return true
    }
}

public struct RuleError: Codable, Sendable, Equatable {
    public var ruleId: String
    public var message: String

    public init(ruleId: String, message: String) {
        self.ruleId = ruleId
        self.message = message
    }
}

/// A result of one rule at or inside a result of another rule. Both results are kept.
public struct MatchOverlap: Codable, Sendable, Equatable {
    public var outerRuleId: String
    public var outerPath: String
    public var innerRuleId: String
    public var innerPath: String

    public init(outerRuleId: String, outerPath: String, innerRuleId: String, innerPath: String) {
        self.outerRuleId = outerRuleId
        self.outerPath = outerPath
        self.innerRuleId = innerRuleId
        self.innerPath = innerPath
    }
}

public struct MatchReport: Codable, Sendable, Equatable {
    /// Largest first, ties by path.
    public var results: [RuleMatchResult]
    /// Rules whose match type has no matcher. Always empty for a library the loader accepted.
    public var unsupportedRuleIds: [String]
    public var errors: [RuleError]
    public var overlaps: [MatchOverlap]
    public var duration: TimeInterval

    public init(results: [RuleMatchResult], unsupportedRuleIds: [String], errors: [RuleError], overlaps: [MatchOverlap],
                duration: TimeInterval) {
        self.results = results
        self.unsupportedRuleIds = unsupportedRuleIds
        self.errors = errors
        self.overlaps = overlaps
        self.duration = duration
    }
}

public struct MatchContext: Sendable {
    /// What "~/" in a rule expands to.
    public var home: URL
    /// The reference time for olderThanDays.
    public var now: Date
    /// Folders searched by dirname rules, "~/" or absolute. Nil means AreaMap.defaultProjectRoots that exist.
    public var projectRoots: [String]?
    /// Where installed apps are looked for, "~/" or absolute (under `systemRoot`), up to 3 levels deep.
    public var applicationFolders: [String]
    /// System locations such as /Library resolve under this. "/" on a real Mac; tests point it at a fixture.
    public var systemRoot: String
    /// Whether an app with exactly this bundle id exists anywhere. Defaults to Launch Services; nil disables it.
    public var isAppRegistered: (@Sendable (String) -> Bool)?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date(), projectRoots: [String]? = nil,
                applicationFolders: [String] = ["/Applications", "~/Applications", "/System/Applications"],
                systemRoot: String = "/",
                isAppRegistered: (@Sendable (String) -> Bool)? = MatchContext.launchServicesLookup) {
        self.home = home
        self.now = now
        self.projectRoots = projectRoots
        self.applicationFolders = applicationFolders
        self.systemRoot = systemRoot
        self.isAppRegistered = isAppRegistered
    }

    /// Asks Launch Services (LSCopyApplicationURLsForBundleIdentifier) whether an app with this bundle id exists.
    public static let launchServicesLookup: @Sendable (String) -> Bool = { LeftoverMatcher.launchServicesKnows($0) }
}

/// One step of a match, reported as rules finish (`RuleMatcher.matchAll(_:context:rulesFinished:)`).
public struct MatchProgress: Sendable {
    /// The rules that just finished: one rule, or every leftover or dirname rule at once.
    public var finishedRuleIds: [String]
    /// What those rules found, before the report keeps one result per path.
    public var results: [RuleMatchResult]
    /// Rules finished so far, including these.
    public var rulesCompleted: Int
    public var rulesTotal: Int

    public init(finishedRuleIds: [String], results: [RuleMatchResult], rulesCompleted: Int, rulesTotal: Int) {
        self.finishedRuleIds = finishedRuleIds
        self.results = results
        self.rulesCompleted = rulesCompleted
        self.rulesTotal = rulesTotal
    }
}
