// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules

// What a removal asks the guard (RemovalRequest) and what the guard answers (GuardDecision).

public enum RemovalMethod: String, Codable, Sendable, Equatable {
    case trash, delete, command
}

/// One item about to be removed, with what the rule and the scan said about it.
public struct RemovalRequest: Codable, Sendable, Equatable {
    /// Absolute.
    public var path: String
    public var ruleId: String
    public var safety: SafetyLevel
    public var method: RemovalMethod
    /// The rule's match, to know its type, names and patterns.
    public var match: RuleMatch
    /// From the scan result.
    public var fullyReadable: Bool

    public init(path: String, ruleId: String, safety: SafetyLevel, method: RemovalMethod, match: RuleMatch, fullyReadable: Bool) {
        self.path = path
        self.ruleId = ruleId
        self.safety = safety
        self.method = method
        self.match = match
        self.fullyReadable = fullyReadable
    }

    public init(result: RuleMatchResult, rule: Rule, method: RemovalMethod) {
        self.init(path: result.path, ruleId: rule.id, safety: rule.safety, method: method, match: rule.match,
                  fullyReadable: result.fullyReadable)
    }
}

public enum DenyReason: Codable, Sendable, Equatable {
    /// The protected item's name, such as "Keychains" or ".ssh".
    case protectedLocation(String)
    case personalFolder
    case mediaLibrary
    case gitFolder
    case gitTracked
    case gitUnverifiable
    case symlink
    case outsideAllowedRoots
    case tooBroad
    case notFullyReadable
    case missing
    case appBundle
    case methodNotAllowed
    case neverLevel
    case notAMatchOfThisRule
    /// A command that is not one of AllowedCommands exactly.
    case commandNotAllowed
    /// The command's tool is not in a folder that command may be installed in, or is not a plain executable.
    case toolNotTrusted
    /// Found by the final check right before removal.
    case inUse([InUseReason])

    /// For the UI.
    public var plainText: String {
        switch self {
        case .protectedLocation(let name): "Inside \(name), which Ununu never touches"
        case .personalFolder: "Inside your personal folders (Desktop, Documents, Pictures, Movies or Music)"
        case .mediaLibrary: "Part of a Photos, Music, TV or Final Cut library"
        case .gitFolder: "Part of a git repository's .git folder"
        case .gitTracked: "Tracked by git"
        case .gitUnverifiable: "Inside a git repository that could not be checked"
        case .symlink: "A symbolic link, or reached through one"
        case .outsideAllowedRoots: "Outside your home folder and /Library"
        case .tooBroad: "A whole top-level folder"
        case .notFullyReadable: "Could not be read completely during the scan"
        case .missing: "No longer exists"
        case .appBundle: "An app"
        case .methodNotAllowed: "Only rebuildable items can be removed directly"
        case .neverLevel: "Ununu never removes this kind of item"
        case .notAMatchOfThisRule: "No longer matches the rule that found it"
        case .commandNotAllowed: "Not a command Ununu is allowed to run"
        case .toolNotTrusted: "The tool is not where Ununu expects it to be installed"
        case .inUse(let reasons): reasons.map(\.plainText).joined(separator: "; ")
        }
    }
}

public enum GuardDecision: Codable, Sendable, Equatable {
    case allowed
    case denied(DenyReason)
}
