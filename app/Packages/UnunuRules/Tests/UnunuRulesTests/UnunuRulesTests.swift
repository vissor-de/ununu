// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
@testable import UnunuRules

// MARK: - Helpers

private func resource(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Resources"))
    return try Data(contentsOf: url)
}

private func load(_ name: String, appVersion: String = "1.0.0") throws -> LoadResult {
    try RuleLoader.load(data: try resource(name), appVersion: appVersion)
}

/// The repository root, from this file's location: Tests/UnunuRulesTests/<file> in app/Packages/UnunuRules.
let repositoryRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // UnunuRulesTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // UnunuRules
    .deletingLastPathComponent()  // Packages
    .deletingLastPathComponent()  // app
    .deletingLastPathComponent()  // ununu

private func invalidProblems(_ body: () throws -> LoadResult) -> [String] {
    do {
        _ = try body()
        Issue.record("expected the library to be rejected")
    } catch RuleLibraryError.invalid(let problems) {
        return problems
    } catch {
        Issue.record("unexpected error: \(error)")
    }
    return []
}

// MARK: - Tests

@Test func validLibraryLoadsExactly() throws {
    let result = try load("valid-library")
    let library = result.library
    #expect(result.skippedRules.isEmpty)
    #expect(library.version == "1.2.3")
    #expect(library.minAppVersion == nil)
    #expect(library.neverLeftover == ["com.autodesk.fusion360", "Autodesk"])
    #expect(library.rules.map(\.id) == ["npm-cache", "node-modules", "old-installers", "maxon-leftovers", "chrome-cache", "docker-data"])

    // Every match type and every step type appears.
    #expect(Set(library.rules.map(\.match.kind)) == Set(RuleMatch.Kind.allCases))
    #expect(Set(library.rules.flatMap(\.action.steps).map(\.kind)) == Set(ActionStep.Kind.allCases))

    let npm = library.rules[0]
    #expect(npm == Rule(
        id: "npm-cache", name: "Npm cache", category: .developer,
        explain: "Explanation of npm-cache.", after: "What happens after removing npm-cache.",
        safety: .safe, stage: 2, source: "Test fixture for npm-cache.",
        regenerate: nil, needsAdmin: false, minSize: 50_000_000,
        inUse: InUse(processes: ["npm", "node"], bundleIds: [], staleDays: 0),
        match: .path(PathMatch(paths: ["~/.npm/_cacache"])),
        action: RuleAction(preferred: .command(CommandStep(run: ["npm", "cache", "clean", "--force"])), fallback: .trash)))

    let nodeModules = library.rules[1]
    #expect(nodeModules.safety == .rebuildable)
    #expect(nodeModules.regenerate == "npm install")
    #expect(nodeModules.inUse == InUse(processes: [], bundleIds: [], staleDays: 14))
    #expect(nodeModules.match == .dirname(DirnameMatch(names: ["node_modules"], withinMarker: ["package.json"], roots: .projects)))
    #expect(nodeModules.action == RuleAction(preferred: .delete, fallback: nil))

    let installers = library.rules[2]
    #expect(installers.match == .filetype(FiletypeMatch(folders: ["~/Downloads"], extensions: ["dmg", "pkg"],
                                                       olderThanDays: 30, minFileSize: 1_000_000)))

    let maxon = library.rules[3]
    #expect(maxon.match == .leftover(LeftoverMatch(bundleIdPrefixes: ["com.maxon"], folderNames: ["Maxon"], appNames: ["Cinema 4D"])))
    #expect(maxon.action == RuleAction(preferred: nil, fallback: .trash))

    // Defaults.
    let chrome = library.rules[4]
    #expect(chrome.needsAdmin == false)
    #expect(chrome.minSize == 0)
    #expect(chrome.inUse.staleDays == 0)
    #expect(chrome.inUse.processes.isEmpty)
    #expect(chrome.regenerate == nil)

    let docker = library.rules[5]
    #expect(docker.action.preferred == .command(CommandStep(run: ["docker", "builder", "prune", "--force"], requiresRunning: ["Docker"])))
    #expect(docker.action.fallback == ActionStep.none)
}

@Test func unknownTypesAreSkipped() throws {
    let result = try load("unknown-types")
    #expect(result.library.rules.map(\.id) == ["adobe-media-cache"])
    #expect(result.skippedRules == [
        SkippedRule(id: "future-match", reason: "unknown match type 'regex'"),
        SkippedRule(id: "future-step", reason: "unknown preferred step type 'shred'"),
    ])
}

@Test func tenProblemsAreAllReported() {
    let problems = invalidProblems { try load("ten-problems") }
    #expect(problems.count == 10, "\(problems)")
    let expected: [(id: String, text: String)] = [
        ("dup", "duplicate id"),
        ("no-regenerate", "regenerate"),
        ("delete-on-safe", "delete"),
        ("admin-on-safe", "needsAdmin"),
        ("too-broad", "too broad"),
        ("dot-dot", "'..'"),
        ("rm-command", "not in the allowed command list"),
        ("semicolon-argument", "forbidden character"),
        ("stage-five", "stage 5"),
        ("negative-stale", "staleDays"),
    ]
    for (id, text) in expected {
        #expect(problems.contains { $0.hasPrefix("rule '\(id)':") && $0.contains(text) }, "missing problem for \(id)")
    }
    #expect(problems.allSatisfy { $0.hasPrefix("rule '") })
}

@Test func neverWithTrashIsRejected() {
    let problems = invalidProblems { try load("never-with-trash") }
    #expect(problems == ["rule 'photos-library': never rules may only have none steps"])
}

@Test func minAppVersionGate() throws {
    #expect(throws: RuleLibraryError.requiresNewerApp(required: "2.0.0", running: "1.4.0")) {
        try load("min-app-version", appVersion: "1.4.0")
    }
    let result = try load("min-app-version", appVersion: "2.0.0")
    #expect(result.library.minAppVersion == "2.0.0")
    #expect(result.library.rules.count == 1)
}

@Test func malformedJSONIsReported() throws {
    let data = try resource("malformed")
    do {
        _ = try RuleLoader.load(data: data, appVersion: "1.0.0")
        Issue.record("expected malformedJSON")
    } catch RuleLibraryError.malformedJSON(let message) {
        #expect(!message.isEmpty)
    }
}

@Test func unknownExtraFieldsAreIgnored() throws {
    let result = try load("extra-fields")
    #expect(result.skippedRules.isEmpty)
    #expect(result.library.rules.map(\.id) == ["user-logs", "claude-vm-bundles"])
    #expect(result.library.rules[0].match == .path(PathMatch(paths: ["~/Library/Logs"])))
    #expect(result.library.rules[0].action == RuleAction(preferred: .trash))
    #expect(result.library.rules[1].category == .aiTools)
}

@Test func semanticVersions() throws {
    let a = try #require(SemanticVersion("1.10.0"))
    let b = try #require(SemanticVersion("1.9.9"))
    #expect(a > b)
    #expect(SemanticVersion("1.0.0") == SemanticVersion("1.0.0"))
    #expect(try #require(SemanticVersion("2.0.0")) > #require(SemanticVersion("1.99.99")))
    for invalid in ["", "1", "1.0", "1.0.0.0", "1.0.x", "01.0.0", "1.0.0-beta", "-1.0.0", "1..0", " 1.0.0", "１.0.0"] {
        #expect(SemanticVersion(invalid) == nil, "\(invalid) should be rejected")
    }
    #expect(throws: RuleLibraryError.self) {
        try RuleLoader.load(data: Data(#"{"version": "1.0", "neverLeftover": [], "rules": []}"#.utf8), appVersion: "1.0.0")
    }
}

@Test func schemaMatchesSwiftEnums() throws {
    let data = try Data(contentsOf: repositoryRoot.appendingPathComponent("rules/schema.json"))
    let schema = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(schema["$schema"] as? String == "https://json-schema.org/draft/2020-12/schema")
    let defs = try #require(schema["$defs"] as? [String: Any])

    func enumValues(_ name: String) throws -> Set<String> {
        let def = try #require(defs[name] as? [String: Any])
        return Set(try #require(def["enum"] as? [String]))
    }
    /// The "type" consts of every alternative in a oneOf of $refs.
    func typeConsts(_ name: String) throws -> Set<String> {
        let def = try #require(defs[name] as? [String: Any])
        let alternatives = try #require(def["oneOf"] as? [[String: Any]])
        return Set(try alternatives.map { alternative in
            let ref = try #require(alternative["$ref"] as? String)
            let target = try #require(defs[String(ref.dropFirst("#/$defs/".count))] as? [String: Any])
            let properties = try #require(target["properties"] as? [String: Any])
            let type = try #require(properties["type"] as? [String: Any])
            return try #require(type["const"] as? String)
        })
    }

    #expect(try enumValues("category") == Set(RuleCategory.allCases.map(\.rawValue)))
    #expect(try enumValues("safety") == Set(SafetyLevel.allCases.map(\.rawValue)))
    #expect(try typeConsts("match") == Set(RuleMatch.Kind.allCases.map(\.rawValue)))
    #expect(try typeConsts("step") == Set(ActionStep.Kind.allCases.map(\.rawValue)))
    #expect(try enumValues("pathSelect") == Set(PathSelect.allCases.map(\.rawValue)))

    // The command allowlist is code only: no enum or const anywhere in the schema names a tool.
    var listed: [String] = []
    func collect(_ value: Any) {
        if let object = value as? [String: Any] {
            for (key, child) in object {
                if key == "enum", let values = child as? [String] { listed += values }
                if key == "const", let value = child as? String { listed.append(value) }
                collect(child)
            }
        } else if let array = value as? [Any] {
            array.forEach(collect)
        }
    }
    collect(schema)
    #expect(Set(listed).isDisjoint(with: AllowedCommands.tools))
    let text = String(decoding: data, as: UTF8.self)
    #expect(!text.contains("\"tmutil\"") && !text.contains("\"pnpm\""))
}

@Test func encodedRulesRoundTrip() throws {
    let library = try load("valid-library").library
    let encoded = try JSONEncoder().encode(library)
    #expect(try JSONDecoder().decode(RuleLibrary.self, from: encoded) == library)
    // What the encoder writes is also a valid library file.
    #expect(try RuleLoader.load(data: encoded, appVersion: "1.0.0").library == library)
}

/// A library with one rule whose preferred step is `xcrun <arguments>`.
private func commandLibrary(_ arguments: [String]) throws -> Data {
    let rule: [String: Any] = [
        "id": "runtimes", "name": "Runtimes", "category": "developer", "explain": "e", "after": "a",
        "safety": "review", "stage": 4, "source": "s", "needsAdmin": true,
        "match": ["type": "path", "paths": ["/System/Library/AssetsV2/x/*.asset"]],
        "action": ["preferred": ["type": "command", "run": ["xcrun", "simctl", "runtime", "delete"] + arguments]],
    ]
    return try JSONSerialization.data(withJSONObject: ["version": "1.0.0", "rules": [rule]])
}

@Test func runtimeIdentifierPlaceholderOnlyAsWholeArgument() throws {
    let loaded = try RuleLoader.load(data: try commandLibrary(["{runtimeIdentifier}"]), appVersion: "1.0.0")
    #expect(loaded.library.rules.first?.action.preferred
        == .command(CommandStep(run: ["xcrun", "simctl", "runtime", "delete", "{runtimeIdentifier}"])))

    for bad in ["x{runtimeIdentifier}", "{other}"] {
        let problems = invalidProblems { try RuleLoader.load(data: try commandLibrary([bad]), appVersion: "1.0.0") }
        #expect(problems.count == 1, "\(problems)")
        #expect(problems.first?.hasPrefix("rule 'runtimes': action.preferred command argument '\(bad)'") == true, "\(problems)")
    }
}

/// A library with one rule whose preferred step runs `run`.
private func oneCommandLibrary(_ run: [String]) throws -> Data {
    let rule: [String: Any] = [
        "id": "tool", "name": "Tool", "category": "developer", "explain": "e", "after": "a",
        "safety": "safe", "stage": 2, "source": "s",
        "match": ["type": "path", "paths": ["~/Library/Caches/tool"]],
        "action": ["preferred": ["type": "command", "run": run], "fallback": ["type": "trash"]],
    ]
    return try JSONSerialization.data(withJSONObject: ["version": "1.0.0", "rules": [rule]])
}

@Test func knownCommandsPassAtLoadTime() throws {
    for allowed in AllowedCommands.commands {
        let loaded = try RuleLoader.load(data: try oneCommandLibrary(allowed.template), appVersion: "1.0.0")
        #expect(loaded.library.rules.count == 1, "\(allowed.template)")
    }
}

@Test func unknownArgumentIsRejectedAtLoadTime() {
    for run in [["npm", "cache", "clean", "--force", "--global"], ["npm", "cache", "clean"], ["docker", "system", "prune", "--force"],
                ["docker", "builder", "prune", "--force", "--all"], ["brew", "cleanup"], ["pip3", "uninstall", "x"]] {
        let problems = invalidProblems { try RuleLoader.load(data: try oneCommandLibrary(run), appVersion: "1.0.0") }
        #expect(problems.count == 1 && problems.first?.contains("is not in the allowed command list") == true, "\(run): \(problems)")
    }
}

@Test func placeholderOutsideItsPatternIsRejected() {
    let template = ["simctl", "runtime", "delete"]
    let good = "5A1B2C3D-0000-4E5F-8A9B-112233445566"
    #expect(AllowedCommands.entry(tool: "xcrun", arguments: template + [good]) != nil)
    for bad in ["5a1b2c3d-0000-4e5f-8a9b-112233445566", "AAAA-0001", "\(good) ", "--all", "../\(good)", "", good + "0"] {
        #expect(!CommandPlaceholder.runtimeIdentifier.accepts(bad), "\(bad)")
        #expect(AllowedCommands.entry(tool: "xcrun", arguments: template + [bad]) == nil, "\(bad)")
    }
    #expect(AllowedCommands.entry(tool: "xcrun", arguments: template + [good, good]) == nil)
    #expect(AllowedCommands.entry(tool: "npm", arguments: ["cache", "clean", "--force"]) != nil)
}

@Test func unknownKeysAreListedAndNeverLeftoverIsChecked() throws {
    var rule = try JSONSerialization.jsonObject(with: try oneCommandLibrary(["npm", "cache", "clean", "--force"])) as! [String: Any]
    var first = (rule["rules"] as! [[String: Any]])[0]
    first["inUse"] = ["staledays": 3]
    first["sourc"] = "typo"
    rule["rules"] = [first]
    let loaded = try RuleLoader.load(data: try JSONSerialization.data(withJSONObject: rule), appVersion: "1.0.0")
    #expect(loaded.unknownKeys == ["rules[0].sourc", "rules[0].inUse.staledays"])

    rule["neverLeftover"] = ["Google", "Google"]
    let problems = invalidProblems { try RuleLoader.load(data: try JSONSerialization.data(withJSONObject: rule), appVersion: "1.0.0") }
    #expect(problems == ["neverLeftover contains a duplicate entry"])
}
