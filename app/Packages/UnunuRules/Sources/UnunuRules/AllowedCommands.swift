// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

// The commands a rule may run and the placeholders their templates may hold, docs/03-rule-library.md.

/// A placeholder a command template may hold, as one whole argument. Each has a strict pattern its filled-in value
/// must match, so a placeholder can never smuggle in another argument.
public enum CommandPlaceholder: String, Sendable, CaseIterable {
    /// A simulator runtime's identifier as `xcrun simctl runtime list -j` reports it: an uppercase UUID.
    case runtimeIdentifier = "{runtimeIdentifier}"

    /// True when `value` is a valid filled-in value.
    public func accepts(_ value: String) -> Bool {
        switch self {
        case .runtimeIdentifier:
            let parts = value.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.map(\.count) == [8, 4, 4, 4, 12] else { return false }
            return parts.allSatisfy { $0.allSatisfy { ("0"..."9").contains($0) || ("A"..."F").contains($0) } }
        }
    }
}

/// One argument of a command template: a fixed word or a placeholder.
public enum CommandArgument: Sendable, Equatable {
    case literal(String)
    case placeholder(CommandPlaceholder)
}

/// One command Ununu may run: a tool, its exact arguments, and the folders the tool may be installed in.
public struct AllowedCommand: Sendable, Equatable {
    public let tool: String
    public let arguments: [CommandArgument]
    /// Absolute, or "~/" under the home folder. One component may be "*" (one folder level, such as a node version).
    public let toolDirectories: [String]

    /// The template as a rule writes it: tool, then arguments with placeholders written as "{name}".
    public var template: [String] {
        [tool] + arguments.map { argument in
            switch argument {
            case .literal(let word): word
            case .placeholder(let placeholder): placeholder.rawValue
            }
        }
    }

    /// True when `directory` (absolute, normalised) is one of `toolDirectories`, "~/" read as `home` and absolute
    /// entries under `systemRoot` ("/" on a real Mac; tests pass a fixture folder).
    public func allowsDirectory(_ directory: String, home: String, systemRoot: String = "/") -> Bool {
        let actual = directory.split(separator: "/").map(String.init)
        return toolDirectories.contains { allowed in
            let expanded = allowed.hasPrefix("~/") ? home + "/" + allowed.dropFirst(2)
                : (systemRoot == "/" ? allowed : systemRoot + allowed)
            let expected = expanded.split(separator: "/").map(String.init)
            guard expected.count == actual.count else { return false }
            return zip(expected, actual).allSatisfy { pattern, name in
                pattern == "*" ? !name.isEmpty && !name.hasPrefix(".") : pattern == name
            }
        }
    }

    /// True when `run` is this template exactly, placeholders written as "{name}".
    public func matchesTemplate(_ run: [String]) -> Bool { run == template }

    /// True when `tool` and `arguments` are this command with every placeholder filled in by a value its pattern
    /// accepts.
    public func matchesResolved(tool: String, arguments: [String]) -> Bool {
        guard tool == self.tool, arguments.count == self.arguments.count else { return false }
        return zip(self.arguments, arguments).allSatisfy { expected, actual in
            switch expected {
            case .literal(let word): actual == word
            case .placeholder(let placeholder): placeholder.accepts(actual)
            }
        }
    }
}

/// Every command a command step may run. Compiled into the app, never taken from the rules file: a rule whose
/// command is not one of these exactly is rejected when the library loads, again when a clean is planned, and the
/// final check refuses it before it runs. See docs/04-safety-model.md "Removal methods".
public enum AllowedCommands {
    static let homebrew = ["/opt/homebrew/bin", "/usr/local/bin"]
    fileprivate static let nodeManagers = ["~/.volta/bin", "~/.npm-global/bin", "~/.nvm/versions/node/*/bin"]

    public static let commands: [AllowedCommand] = [
        AllowedCommand(tool: "npm", arguments: [.literal("cache"), .literal("clean"), .literal("--force")],
                       toolDirectories: homebrew + nodeManagers),
        AllowedCommand(tool: "pnpm", arguments: [.literal("store"), .literal("prune")],
                       toolDirectories: homebrew + nodeManagers + ["~/Library/pnpm"]),
        AllowedCommand(tool: "yarn", arguments: [.literal("cache"), .literal("clean")],
                       toolDirectories: homebrew + nodeManagers),
        AllowedCommand(tool: "bun", arguments: [.literal("pm"), .literal("cache"), .literal("rm")],
                       toolDirectories: homebrew + ["~/.bun/bin"]),
        // Not /usr/bin: there pip3 is a shim that asks to install the Command Line Tools when they are missing.
        AllowedCommand(tool: "pip3", arguments: [.literal("cache"), .literal("purge")],
                       toolDirectories: homebrew),
        AllowedCommand(tool: "pod", arguments: [.literal("cache"), .literal("clean"), .literal("--all")],
                       toolDirectories: homebrew),
        AllowedCommand(tool: "xcrun", arguments: [.literal("simctl"), .literal("runtime"), .literal("delete"),
                                                  .placeholder(.runtimeIdentifier)],
                       toolDirectories: ["/usr/bin"]),
        // Only the build cache: images, containers and volumes stay.
        AllowedCommand(tool: "docker", arguments: [.literal("builder"), .literal("prune"), .literal("--force")],
                       toolDirectories: homebrew + ["~/.docker/bin"]),
    ]

    /// The tools of `commands`.
    public static var tools: Set<String> { Set(commands.map(\.tool)) }

    /// The entry whose template is `run` exactly, or nil.
    public static func entry(forTemplate run: [String]) -> AllowedCommand? {
        commands.first { $0.matchesTemplate(run) }
    }

    /// The entry `tool` with these filled-in arguments belongs to, or nil.
    public static func entry(tool: String, arguments: [String]) -> AllowedCommand? {
        commands.first { $0.matchesResolved(tool: tool, arguments: arguments) }
    }

    /// Characters no command argument may contain. Commands never run through a shell, this is defence in depth.
    public static let forbiddenCharacters: Set<Character> = [";", "|", "&", "`", "$", ">", "<", "\n"]
    /// The runtime identifier placeholder, as written in rules.
    public static let runtimeIdentifierPlaceholder = CommandPlaceholder.runtimeIdentifier.rawValue

    /// Nil when the argument is allowed, else what is wrong with it.
    public static func problem(with argument: String) -> String? {
        if argument.contains(where: { forbiddenCharacters.contains($0) }) { return "contains a forbidden character" }
        if CommandPlaceholder(rawValue: argument) == nil && argument.contains(where: { $0 == "{" || $0 == "}" }) {
            return "contains '{' or '}' other than a whole-argument placeholder such as \(runtimeIdentifierPlaceholder)"
        }
        return nil
    }
}
