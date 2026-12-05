// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import os

/// Reads, validates and converts a rule library file.
///
/// - Syntax errors throw `malformedJSON`.
/// - A file whose `minAppVersion` is above the running app throws `requiresNewerApp` as a whole.
/// - A rule with an unknown match or step type is skipped and listed in `skippedRules`; the others load.
/// - Unknown extra fields are ignored, but listed in `unknownKeys` and logged (`ununu-rules validate` fails on them).
/// - Every other problem is collected, and the whole file is rejected with `invalid` listing all of them.
public enum RuleLoader {
    private static let logger = Logger(subsystem: "app.ununu", category: "RuleLoader")

    public static func load(data: Data, appVersion: String) throws -> LoadResult {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw RuleLibraryError.malformedJSON((error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
                ?? error.localizedDescription)
        }

        let raw: RawLibrary
        do {
            raw = try JSONDecoder().decode(RawLibrary.self, from: data)
        } catch {
            throw RuleLibraryError.invalid([describe(error)])
        }

        guard let running = SemanticVersion(appVersion) else {
            throw RuleLibraryError.invalid(["app version '\(appVersion)' is not MAJOR.MINOR.PATCH"])
        }

        var problems: [String] = []

        if let minimum = raw.minAppVersion {
            if let required = SemanticVersion(minimum) {
                if required > running { throw RuleLibraryError.requiresNewerApp(required: minimum, running: appVersion) }
            } else {
                problems.append("minAppVersion '\(minimum)' is not MAJOR.MINOR.PATCH")
            }
        }

        let version = raw.version ?? ""
        if raw.version == nil {
            problems.append("version is missing")
        } else if SemanticVersion(version) == nil {
            problems.append("version '\(version)' is not MAJOR.MINOR.PATCH")
        }

        let neverLeftover = raw.neverLeftover ?? []
        if neverLeftover.contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            problems.append("neverLeftover contains an empty entry")
        }
        if Set(neverLeftover).count != neverLeftover.count {
            problems.append("neverLeftover contains a duplicate entry")
        }

        guard let rawRules = raw.rules else {
            throw RuleLibraryError.invalid(problems + ["rules is missing"])
        }

        var seen = Set<String>()
        var rules: [Rule] = []
        var skipped: [SkippedRule] = []

        for (index, rawRule) in rawRules.enumerated() {
            let name = rawRule.id.map { "rule '\($0)'" } ?? "rule #\(index + 1)"
            if let id = rawRule.id, !seen.insert(id).inserted {
                problems.append("\(name): duplicate id")
            }
            if let reason = unknownType(in: rawRule) {
                skipped.append(SkippedRule(id: rawRule.id ?? "#\(index + 1)", reason: reason))
                continue
            }
            var ruleProblems: [String] = []
            if let rule = convert(rawRule, problems: &ruleProblems), ruleProblems.isEmpty {
                rules.append(rule)
            }
            problems += ruleProblems.map { "\(name): \($0)" }
        }

        guard problems.isEmpty else { throw RuleLibraryError.invalid(problems) }
        let library = RuleLibrary(version: version, minAppVersion: raw.minAppVersion, neverLeftover: neverLeftover, rules: rules)
        let unknown = unknownKeys(in: object)
        for key in unknown { logger.warning("Unknown key in the rule library: \(key, privacy: .public)") }
        return LoadResult(library: library, skippedRules: skipped, unknownKeys: unknown)
    }

    // MARK: - Unknown keys

    fileprivate static let libraryKeys: Set<String> = ["version", "minAppVersion", "neverLeftover", "rules"]
    fileprivate static let ruleKeys: Set<String> = ["id", "name", "category", "explain", "after", "safety", "stage", "source",
                                        "regenerate", "needsAdmin", "minSize", "inUse", "match", "action"]
    fileprivate static let inUseKeys: Set<String> = ["processes", "bundleIds", "staleDays"]
    fileprivate static let matchKeys: [String: Set<String>] = [
        "path": ["type", "paths", "select"],
        "dirname": ["type", "names", "withinMarker", "roots"],
        "filetype": ["type", "folders", "extensions", "olderThanDays", "minFileSize"],
        "leftover": ["type", "bundleIdPrefixes", "folderNames", "appNames", "generic"],
    ]
    fileprivate static let actionKeys: Set<String> = ["preferred", "fallback"]
    fileprivate static let stepKeys: [String: Set<String>] = [
        "command": ["type", "run", "requiresRunning"], "trash": ["type"], "delete": ["type"], "none": ["type"],
    ]

    /// Every key the loader does not read, as a path such as "rules[3].inUse.staledays". Keys inside a match or step
    /// of an unknown type are not listed: such a rule is skipped anyway.
    static func unknownKeys(in object: Any) -> [String] {
        guard let library = object as? [String: Any] else { return [] }
        var unknown = extra(library, libraryKeys, at: "")
        for (index, rule) in ((library["rules"] as? [Any]) ?? []).enumerated() {
            guard let rule = rule as? [String: Any] else { continue }
            let at = "rules[\(index)]"
            unknown += extra(rule, ruleKeys, at: at)
            if let inUse = rule["inUse"] as? [String: Any] { unknown += extra(inUse, inUseKeys, at: at + ".inUse") }
            if let match = rule["match"] as? [String: Any], let type = match["type"] as? String, let keys = matchKeys[type] {
                unknown += extra(match, keys, at: at + ".match")
            }
            if let action = rule["action"] as? [String: Any] {
                unknown += extra(action, actionKeys, at: at + ".action")
                for label in ["preferred", "fallback"] {
                    if let step = action[label] as? [String: Any], let type = step["type"] as? String, let keys = stepKeys[type] {
                        unknown += extra(step, keys, at: at + ".action." + label)
                    }
                }
            }
        }
        return unknown
    }

    private static func extra(_ object: [String: Any], _ known: Set<String>, at path: String) -> [String] {
        object.keys.filter { !known.contains($0) }.sorted().map { path.isEmpty ? $0 : path + "." + $0 }
    }

    // MARK: - Forward compatibility

    private static func unknownType(in rule: RawRule) -> String? {
        if let type = rule.match?.type, RuleMatch.Kind(rawValue: type) == nil {
            return "unknown match type '\(type)'"
        }
        for (label, step) in [("preferred", rule.action?.preferred), ("fallback", rule.action?.fallback)] {
            if let type = step?.type, ActionStep.Kind(rawValue: type) == nil {
                return "unknown \(label) step type '\(type)'"
            }
        }
        return nil
    }

    // MARK: - Conversion and validation

    /// Lowercase kebab case: one or more parts of a to z and 0 to 9, joined by single hyphens.
    static func isKebabCase(_ id: String) -> Bool {
        let parts = id.split(separator: "-", omittingEmptySubsequences: false)
        return parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        }
    }

    /// Paths that would claim far too much. Compared after removing a trailing "/".
    fileprivate static let tooBroadPaths: Set<String> = ["/", "~", "/Users", "/System", "/Library", "/Applications", "~/Library"]

    private static func convert(_ r: RawRule, problems p: inout [String]) -> Rule? {
        func required(_ value: String?, _ field: String) -> String {
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                p.append("\(field) is missing or empty")
                return ""
            }
            return value
        }

        let id = required(r.id, "id")
        if !id.isEmpty, !isKebabCase(id) {
            p.append("id '\(id)' must be lowercase kebab case")
        }
        let name = required(r.name, "name")
        let explain = required(r.explain, "explain")
        let after = required(r.after, "after")
        let source = required(r.source, "source")

        let category = RuleCategory(rawValue: r.category ?? "")
        if category == nil {
            p.append("category '\(r.category ?? "")' is not one of \(RuleCategory.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let safety = SafetyLevel(rawValue: r.safety ?? "")
        if safety == nil {
            p.append("safety '\(r.safety ?? "")' is not one of \(SafetyLevel.allCases.map(\.rawValue).joined(separator: ", "))")
        }

        let stage = r.stage ?? 0
        if r.stage == nil {
            p.append("stage is missing")
        } else if !(1...4).contains(stage) {
            p.append("stage \(stage) is outside 1...4")
        }

        let regenerate = r.regenerate.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        if safety == .rebuildable && regenerate == nil {
            p.append("rebuildable rules need regenerate")
        }

        let needsAdmin = r.needsAdmin ?? false
        if needsAdmin && safety != nil && safety != .review {
            p.append("needsAdmin requires safety review")
        }

        let minSize = r.minSize ?? 0
        if minSize < 0 { p.append("minSize \(minSize) is negative") }

        let inUse = InUse(processes: r.inUse?.processes ?? [], bundleIds: r.inUse?.bundleIds ?? [],
                          staleDays: r.inUse?.staleDays ?? 0)
        for bundleId in inUse.bundleIds where bundleId.isEmpty || (bundleId.contains("*") && !(bundleId.hasSuffix(".*")
            && bundleId.dropLast(2).allSatisfy { $0 != "*" } && bundleId.count > 2)) {
            p.append("inUse.bundleIds '\(bundleId)' may hold * only as a final .*")
        }
        if inUse.staleDays < 0 { p.append("inUse.staleDays \(inUse.staleDays) is negative") }

        let match = r.match.flatMap { convertMatch($0, problems: &p) }
        if r.match == nil { p.append("match is missing") }

        let action = convertAction(r.action, safety: safety, problems: &p)

        guard let category, let safety, let match, let action else { return nil }
        return Rule(id: id, name: name, category: category, explain: explain, after: after, safety: safety,
                    stage: stage, source: source, regenerate: regenerate, needsAdmin: needsAdmin, minSize: minSize,
                    inUse: inUse, match: match, action: action)
    }

    private static func convertMatch(_ m: RawMatch, problems p: inout [String]) -> RuleMatch? {
        guard let type = m.type else {
            p.append("match.type is missing")
            return nil
        }
        // Unknown types are skipped before conversion; this guard only keeps a bad library from crashing the app.
        guard let kind = RuleMatch.Kind(rawValue: type) else {
            p.append("match.type '\(type)' is not known")
            return nil
        }
        switch kind {
        case .path:
            let paths = m.paths ?? []
            if paths.isEmpty { p.append("match.paths is empty") }
            paths.forEach { checkPath($0, field: "path", problems: &p) }
            var select = PathSelect.all
            if let raw = m.select {
                if let value = PathSelect(rawValue: raw) { select = value } else {
                    p.append("match.select '\(raw)' is not all, newest or allButNewest")
                }
            }
            return .path(PathMatch(paths: paths, select: select))

        case .dirname:
            let names = m.names ?? []
            if names.isEmpty || names.contains(where: { $0.isEmpty || $0.contains("/") }) {
                p.append("match.names must be non-empty folder names")
            }
            var roots = DirnameRoots.projects
            if let raw = m.roots {
                if let value = DirnameRoots(rawValue: raw) { roots = value } else { p.append("match.roots '\(raw)' is not projects") }
            }
            return .dirname(DirnameMatch(names: names, withinMarker: m.withinMarker ?? [], roots: roots))

        case .filetype:
            let folders = m.folders ?? []
            let extensions = m.extensions ?? []
            if folders.isEmpty { p.append("match.folders is empty") }
            folders.forEach { checkPath($0, field: "folder", problems: &p) }
            // An empty list means any extension; the field itself must be present.
            if m.extensions == nil { p.append("match.extensions is missing") }
            for ext in extensions where ext.isEmpty || !ext.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) }) {
                p.append("extension '\(ext)' must be lowercase letters and digits only, without a dot")
            }
            if let days = m.olderThanDays, days < 0 { p.append("match.olderThanDays \(days) is negative") }
            if let size = m.minFileSize, size < 0 { p.append("match.minFileSize \(size) is negative") }
            return .filetype(FiletypeMatch(folders: folders, extensions: extensions,
                                           olderThanDays: m.olderThanDays, minFileSize: m.minFileSize))

        case .leftover:
            let match = LeftoverMatch(bundleIdPrefixes: m.bundleIdPrefixes ?? [], folderNames: m.folderNames ?? [],
                                      appNames: m.appNames ?? [], generic: m.generic ?? false)
            if !match.generic && match.bundleIdPrefixes.isEmpty && match.folderNames.isEmpty && match.appNames.isEmpty {
                p.append("leftover match needs generic true or bundleIdPrefixes, folderNames or appNames")
            }
            return .leftover(match)
        }
    }

    private static func checkPath(_ path: String, field: String, problems p: inout [String]) {
        guard path.hasPrefix("~/") || path.hasPrefix("/") || path == "~" else {
            p.append("\(field) '\(path)' must start with ~/ or /")
            return
        }
        if path.split(separator: "/").contains("..") {
            p.append("\(field) '\(path)' contains '..'")
            return
        }
        var trimmed = path
        while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
        if tooBroadPaths.contains(trimmed) {
            p.append("\(field) '\(path)' is too broad")
        }
    }

    private static func convertAction(_ a: RawAction?, safety: SafetyLevel?, problems p: inout [String]) -> RuleAction? {
        guard let a, a.preferred != nil || a.fallback != nil else {
            p.append("action needs a preferred or a fallback step")
            return nil
        }
        var ok = true
        func step(_ raw: RawStep?, _ label: String) -> ActionStep? {
            guard let raw else { return nil }
            guard let type = raw.type else {
                p.append("action.\(label).type is missing")
                ok = false
                return nil
            }
            guard let kind = ActionStep.Kind(rawValue: type) else {
                p.append("action.\(label).type '\(type)' is not known")
                ok = false
                return nil
            }
            switch kind {
            case .trash: return .trash
            case .delete: return .delete
            case .none: return ActionStep.none
            case .command:
                // Commands never run through a shell. Only the commands compiled into AllowedCommands may run.
                let run = raw.run ?? []
                var argumentProblem = false
                for argument in run {
                    if let problem = AllowedCommands.problem(with: argument) {
                        p.append("action.\(label) command argument '\(argument)' \(problem)")
                        argumentProblem = true
                    }
                }
                if run.isEmpty {
                    p.append("action.\(label) command run is empty")
                } else if !argumentProblem && AllowedCommands.entry(forTemplate: run) == nil {
                    let command = run.joined(separator: " ")
                    p.append("action.\(label) command '\(command)' is not in the allowed command list")
                    logger.error("Rejected a rule command not in the allowed list: \(command, privacy: .public)")
                }
                return .command(CommandStep(run: run, requiresRunning: raw.requiresRunning ?? []))
            }
        }

        let action = RuleAction(preferred: step(a.preferred, "preferred"), fallback: step(a.fallback, "fallback"))
        if action.steps.contains(.delete) && safety != nil && safety != .rebuildable {
            p.append("a delete step is only allowed for rebuildable rules")
        }
        if safety == .never && action.steps.contains(where: { $0 != ActionStep.none }) {
            p.append("never rules may only have none steps")
        }
        return ok ? action : nil
    }

    private static func describe(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return String(describing: error) }
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        switch error {
        case .typeMismatch(let type, let context): return "\(path(context)): expected \(type)"
        case .valueNotFound(let type, let context): return "\(path(context)): expected \(type), found null"
        case .keyNotFound(let key, let context): return "\(path(context)): missing \(key.stringValue)"
        case .dataCorrupted(let context): return "\(path(context)): \(context.debugDescription)"
        @unknown default: return String(describing: error)
        }
    }
}

// MARK: - Raw file shape: every field optional, so all problems can be collected at once.

private struct RawLibrary: Decodable {
    var version: String?
    var minAppVersion: String?
    var neverLeftover: [String]?
    var rules: [RawRule]?
}

private struct RawRule: Decodable {
    var id: String?
    var name: String?
    var category: String?
    var explain: String?
    var after: String?
    var safety: String?
    var stage: Int?
    var source: String?
    var regenerate: String?
    var needsAdmin: Bool?
    var minSize: Int64?
    var inUse: RawInUse?
    var match: RawMatch?
    var action: RawAction?
}

private struct RawInUse: Decodable {
    var processes: [String]?
    var bundleIds: [String]?
    var staleDays: Int?
}

private struct RawMatch: Decodable {
    var type: String?
    var paths: [String]?
    var select: String?
    var names: [String]?
    var withinMarker: [String]?
    var roots: String?
    var folders: [String]?
    var extensions: [String]?
    var olderThanDays: Int?
    var minFileSize: Int64?
    var bundleIdPrefixes: [String]?
    var folderNames: [String]?
    var appNames: [String]?
    var generic: Bool?
}

private struct RawAction: Decodable {
    var preferred: RawStep?
    var fallback: RawStep?
}

private struct RawStep: Decodable {
    var type: String?
    var run: [String]?
    var requiresRunning: [String]?
}
