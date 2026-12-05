// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

// The rule library format, see docs/03-rule-library.md "Rule fields" and rules/schema.json.
// Files are read through RuleLoader, which validates them and applies defaults.
// The Codable conformances below are for round trips of already validated values.

public enum RuleCategory: String, Codable, Sendable, CaseIterable {
    case developer
    case creative
    case apps
    case system
    case downloads
    case leftovers
    case browsers
    case aiTools = "ai-tools"
}

/// Definitions in docs/04-safety-model.md.
public enum SafetyLevel: String, Codable, Sendable, CaseIterable {
    case safe
    case rebuildable
    case review
    case never
}

// MARK: - Match

/// Fixed paths starting with "~/" or "/", with * ** ? globs.
/// Which of a path pattern's matches a rule keeps.
public enum PathSelect: String, Codable, Sendable, CaseIterable {
    case all
    /// Only the match whose last component sorts highest (version aware).
    case newest
    /// Every match except the newest.
    case allButNewest
}

public struct PathMatch: Codable, Sendable, Equatable {
    public var paths: [String]
    /// Applied to each pattern's own matches, after expansion. Default all.
    public var select: PathSelect

    public init(paths: [String], select: PathSelect = .all) {
        self.paths = paths
        self.select = select
    }

    private enum CodingKeys: String, CodingKey { case paths, select }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        paths = try container.decode([String].self, forKey: .paths)
        select = try container.decodeIfPresent(PathSelect.self, forKey: .select) ?? .all
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(paths, forKey: .paths)
        if select != .all { try container.encode(select, forKey: .select) }
    }

    /// Orders names the way versions sort: when both names have a run of digits, the first runs compare as
    /// numbers (v11 > v10 > v3); otherwise, or when the numbers are equal, by name.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        func firstNumber(_ s: String) -> Int? {
            let digits = s.drop(while: { !$0.isASCII || !$0.isNumber }).prefix(while: { $0.isASCII && $0.isNumber })
            return digits.isEmpty ? nil : Int(digits.prefix(18))
        }
        if let x = firstNumber(a), let y = firstNumber(b), x != y { return x > y }
        return a > b
    }

    /// Applies `select` to one pattern's matches.
    public func selecting(_ matches: [String]) -> [String] {
        guard select != .all, matches.count > 0 else { return matches }
        func name(_ path: String) -> String { (path as NSString).lastPathComponent }
        let newest = matches.max { PathMatch.isNewer(name($1), than: name($0)) || (name($0) == name($1) && $0 < $1) }!
        return select == .newest ? [newest] : matches.filter { $0 != newest }
    }
}

public enum DirnameRoots: String, Codable, Sendable, CaseIterable {
    /// The user's project roots (Settings, docs/05).
    case projects
}

/// A folder name found under the project roots, optionally only next to a marker file.
public struct DirnameMatch: Codable, Sendable, Equatable {
    public var names: [String]
    /// Any of these next to the folder. Empty means no marker is needed.
    public var withinMarker: [String]
    public var roots: DirnameRoots

    public init(names: [String], withinMarker: [String] = [], roots: DirnameRoots = .projects) {
        self.names = names
        self.withinMarker = withinMarker
        self.roots = roots
    }
}

/// Files by extension in folders.
public struct FiletypeMatch: Codable, Sendable, Equatable {
    public var folders: [String]
    /// Lowercase, without the dot. Empty means any extension.
    public var extensions: [String]
    public var olderThanDays: Int?
    public var minFileSize: Int64?

    public init(folders: [String], extensions: [String], olderThanDays: Int? = nil, minFileSize: Int64? = nil) {
        self.folders = folders
        self.extensions = extensions
        self.olderThanDays = olderThanDays
        self.minFileSize = minFileSize
    }
}

/// Support files of apps that are no longer installed.
public struct LeftoverMatch: Codable, Sendable, Equatable {
    public var bundleIdPrefixes: [String]
    public var folderNames: [String]
    /// Installed app names whose presence means it is not a leftover.
    public var appNames: [String]
    /// The catch-all rule: any bundle-id-like entry whose vendor has no installed app (docs/03, Leftovers).
    public var generic: Bool

    public init(bundleIdPrefixes: [String] = [], folderNames: [String] = [], appNames: [String] = [], generic: Bool = false) {
        self.bundleIdPrefixes = bundleIdPrefixes
        self.folderNames = folderNames
        self.appNames = appNames
        self.generic = generic
    }
}

public enum RuleMatch: Sendable, Equatable {
    case path(PathMatch)
    case dirname(DirnameMatch)
    case filetype(FiletypeMatch)
    case leftover(LeftoverMatch)

    /// The JSON "type" values.
    public enum Kind: String, Sendable, CaseIterable {
        case path, dirname, filetype, leftover
    }

    public var kind: Kind {
        switch self {
        case .path: .path
        case .dirname: .dirname
        case .filetype: .filetype
        case .leftover: .leftover
        }
    }
}

// MARK: - Action

/// A tool's own cleanup command. Run without a shell; `run` must be one of AllowedCommands.commands exactly.
public struct CommandStep: Codable, Sendable, Equatable {
    public var run: [String]
    /// Processes that must be running for the command to work, such as Docker.
    public var requiresRunning: [String]

    public init(run: [String], requiresRunning: [String] = []) {
        self.run = run
        self.requiresRunning = requiresRunning
    }
}

public enum ActionStep: Sendable, Equatable {
    case command(CommandStep)
    case trash
    case delete
    case none

    /// The JSON "type" values.
    public enum Kind: String, Sendable, CaseIterable {
        case command, trash, delete, none
    }

    public var kind: Kind {
        switch self {
        case .command: .command
        case .trash: .trash
        case .delete: .delete
        case .none: .none
        }
    }
}

public struct RuleAction: Codable, Sendable, Equatable {
    public var preferred: ActionStep?
    public var fallback: ActionStep?

    public init(preferred: ActionStep? = nil, fallback: ActionStep? = nil) {
        self.preferred = preferred
        self.fallback = fallback
    }

    /// The steps present, preferred first.
    public var steps: [ActionStep] { [preferred, fallback].compactMap { $0 } }
}

// MARK: - Rule

public struct InUse: Codable, Sendable, Equatable {
    public var processes: [String]
    public var bundleIds: [String]
    /// Only match when nothing inside changed for this many days. 0 means no staleness check.
    public var staleDays: Int

    public init(processes: [String] = [], bundleIds: [String] = [], staleDays: Int = 0) {
        self.processes = processes
        self.bundleIds = bundleIds
        self.staleDays = staleDays
    }

    /// True when a running app's bundle id is listed. An entry ending in ".*" matches every bundle id that starts
    /// with the part before it, by whole components: "com.adobe.PremierePro.*" matches com.adobe.PremierePro.25
    /// but not com.adobe.PremierePros.25 or com.adobe.PremierePro itself.
    public func matchesBundleId(_ bundleId: String) -> Bool {
        bundleIds.contains { entry in
            if entry.hasSuffix(".*") { return bundleId.hasPrefix(String(entry.dropLast(1))) && bundleId.count > entry.count - 1 }
            return entry == bundleId
        }
    }
}

public struct Rule: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var category: RuleCategory
    public var explain: String
    public var after: String
    public var safety: SafetyLevel
    /// Clean order from docs/04: 1 stale project folders, 2 package stores and caches, 3 app caches, 4 everything else.
    public var stage: Int
    /// Where the knowledge comes from: a doc link or a reproduction note.
    public var source: String
    /// How to get it back, required for rebuildable rules, such as "npm install".
    public var regenerate: String?
    public var needsAdmin: Bool
    public var minSize: Int64
    public var inUse: InUse
    public var match: RuleMatch
    public var action: RuleAction

    public init(id: String, name: String, category: RuleCategory, explain: String, after: String, safety: SafetyLevel,
                stage: Int, source: String, regenerate: String? = nil, needsAdmin: Bool = false, minSize: Int64 = 0,
                inUse: InUse = InUse(), match: RuleMatch, action: RuleAction) {
        self.id = id
        self.name = name
        self.category = category
        self.explain = explain
        self.after = after
        self.safety = safety
        self.stage = stage
        self.source = source
        self.regenerate = regenerate
        self.needsAdmin = needsAdmin
        self.minSize = minSize
        self.inUse = inUse
        self.match = match
        self.action = action
    }
}

public struct RuleLibrary: Codable, Sendable, Equatable {
    public var version: String
    public var minAppVersion: String?
    /// Bundle ids or folder names that are never reported as leftovers.
    public var neverLeftover: [String]
    public var rules: [Rule]

    public init(version: String, minAppVersion: String? = nil, neverLeftover: [String] = [], rules: [Rule] = []) {
        self.version = version
        self.minAppVersion = minAppVersion
        self.neverLeftover = neverLeftover
        self.rules = rules
    }
}

/// A rule an older app cannot understand (unknown match or step type). Skipped, not an error.
public struct SkippedRule: Codable, Sendable, Equatable {
    public var id: String
    public var reason: String

    public init(id: String, reason: String) {
        self.id = id
        self.reason = reason
    }
}

public struct LoadResult: Sendable, Equatable {
    public var library: RuleLibrary
    public var skippedRules: [SkippedRule]
    /// Keys the loader does not know, such as "rules[3].inUse.staledays". They are ignored (a newer file may add
    /// fields), but logged and reported by `ununu-rules validate`, which fails on them, so a typo cannot silently
    /// drop a check.
    public var unknownKeys: [String]

    public init(library: RuleLibrary, skippedRules: [SkippedRule], unknownKeys: [String] = []) {
        self.library = library
        self.skippedRules = skippedRules
        self.unknownKeys = unknownKeys
    }
}

public enum RuleLibraryError: Error, Equatable, CustomStringConvertible {
    /// Every problem found, each naming the rule it belongs to.
    case invalid([String])
    case requiresNewerApp(required: String, running: String)
    case malformedJSON(String)

    public var description: String {
        switch self {
        case .invalid(let problems): "The rule library is invalid:\n" + problems.map { "- " + $0 }.joined(separator: "\n")
        case .requiresNewerApp(let required, let running): "The rule library needs app version \(required) or newer (running \(running))."
        case .malformedJSON(let message): "The rule library is not valid JSON: \(message)"
        }
    }
}

// MARK: - Codable for the tagged enums ("type" plus the fields of the case)

private enum TypeKey: String, CodingKey { case type }

extension RuleMatch: Codable {
    public init(from decoder: Decoder) throws {
        let type = try decoder.container(keyedBy: TypeKey.self).decode(String.self, forKey: .type)
        guard let kind = Kind(rawValue: type) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown match type \(type)"))
        }
        switch kind {
        case .path: self = .path(try PathMatch(from: decoder))
        case .dirname: self = .dirname(try DirnameMatch(from: decoder))
        case .filetype: self = .filetype(try FiletypeMatch(from: decoder))
        case .leftover: self = .leftover(try LeftoverMatch(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: TypeKey.self)
        try container.encode(kind.rawValue, forKey: .type)
        switch self {
        case .path(let m): try m.encode(to: encoder)
        case .dirname(let m): try m.encode(to: encoder)
        case .filetype(let m): try m.encode(to: encoder)
        case .leftover(let m): try m.encode(to: encoder)
        }
    }
}

extension ActionStep: Codable {
    public init(from decoder: Decoder) throws {
        let type = try decoder.container(keyedBy: TypeKey.self).decode(String.self, forKey: .type)
        guard let kind = Kind(rawValue: type) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown step type \(type)"))
        }
        switch kind {
        case .command: self = .command(try CommandStep(from: decoder))
        case .trash: self = .trash
        case .delete: self = .delete
        case .none: self = .none
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: TypeKey.self)
        try container.encode(kind.rawValue, forKey: .type)
        if case .command(let step) = self { try step.encode(to: encoder) }
    }
}
