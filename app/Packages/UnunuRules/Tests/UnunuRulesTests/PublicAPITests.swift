// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
@testable import UnunuRules

// Direct tests for small public helpers that other tests only reach through the loader or the matcher.

@Test func ruleIdsMustBeLowercaseKebabCase() {
    for valid in ["npm-cache", "a1", "a", "stale-node-modules", "x-1-y"] {
        #expect(RuleLoader.isKebabCase(valid), "\(valid)")
    }
    for invalid in ["", "-a", "a-", "a--b", "Npm", "a_b", "npm cache", "é"] {
        #expect(!RuleLoader.isKebabCase(invalid), "\(invalid)")
    }
}

@Test func selectingPicksTheNewestByVersionThenPath() {
    let matches = ["/a/v3", "/a/v10", "/b/v10"]
    #expect(PathMatch(paths: [], select: .all).selecting(matches) == matches)
    // Equal names: the larger path counts as the newest, so the choice never depends on the input order.
    #expect(PathMatch(paths: [], select: .newest).selecting(matches) == ["/b/v10"])
    #expect(PathMatch(paths: [], select: .newest).selecting(matches.reversed()) == ["/b/v10"])
    #expect(PathMatch(paths: [], select: .allButNewest).selecting(matches) == ["/a/v3", "/a/v10"])
    #expect(PathMatch(paths: [], select: .newest).selecting([]) == [])
    #expect(PathMatch(paths: [], select: .allButNewest).selecting(["/only/v1"]) == [])
}

private func command(_ tool: String) throws -> AllowedCommand {
    try #require(AllowedCommands.commands.first { $0.tool == tool })
}

@Test func allowsDirectoryComparesWholeComponents() throws {
    let npm = try command("npm")
    let home = "/Users/someone"
    #expect(npm.allowsDirectory("/opt/homebrew/bin", home: home))
    #expect(npm.allowsDirectory("/usr/local/bin", home: home))
    #expect(npm.allowsDirectory(home + "/.volta/bin", home: home))
    #expect(!npm.allowsDirectory("/opt/homebrew/bin/sub", home: home))
    #expect(!npm.allowsDirectory("/opt/homebrew", home: home))
    #expect(!npm.allowsDirectory("/usr/bin", home: home))
    #expect(!npm.allowsDirectory("/Users/other/.volta/bin", home: home))

    // "*" is one visible folder level.
    #expect(npm.allowsDirectory(home + "/.nvm/versions/node/v22.1.0/bin", home: home))
    #expect(!npm.allowsDirectory(home + "/.nvm/versions/node/.hidden/bin", home: home))
    #expect(!npm.allowsDirectory(home + "/.nvm/versions/node/bin", home: home))
    #expect(!npm.allowsDirectory(home + "/.nvm/versions/node/a/b/bin", home: home))

    // Absolute entries move under the system root; home entries do not.
    let root = "/tmp/fake-root"
    #expect(npm.allowsDirectory(root + "/opt/homebrew/bin", home: home, systemRoot: root))
    #expect(!npm.allowsDirectory("/opt/homebrew/bin", home: home, systemRoot: root))
    #expect(npm.allowsDirectory(home + "/.volta/bin", home: home, systemRoot: root))

    let xcrun = try command("xcrun")
    #expect(xcrun.allowsDirectory("/usr/bin", home: home))
    #expect(!xcrun.allowsDirectory("/opt/homebrew/bin", home: home))
}

@Test func templateAndResolvedMatching() throws {
    let xcrun = try command("xcrun")
    let id = "5A1B2C3D-0000-4E5F-8A9B-112233445566"
    #expect(xcrun.template == ["xcrun", "simctl", "runtime", "delete", "{runtimeIdentifier}"])
    #expect(xcrun.matchesTemplate(xcrun.template))
    #expect(!xcrun.matchesTemplate(["xcrun", "simctl", "runtime", "delete", id]))
    #expect(!xcrun.matchesTemplate(["simctl", "runtime", "delete", "{runtimeIdentifier}"]))

    #expect(xcrun.matchesResolved(tool: "xcrun", arguments: ["simctl", "runtime", "delete", id]))
    #expect(!xcrun.matchesResolved(tool: "xcrun", arguments: ["simctl", "runtime", "delete", "{runtimeIdentifier}"]))
    #expect(!xcrun.matchesResolved(tool: "xcrun", arguments: ["simctl", "runtime", "delete"]))
    #expect(!xcrun.matchesResolved(tool: "/usr/bin/xcrun", arguments: ["simctl", "runtime", "delete", id]))
    #expect(!xcrun.matchesResolved(tool: "xcrun", arguments: ["simctl", "runtime", "remove", id]))

    let npm = try command("npm")
    #expect(npm.matchesTemplate(["npm", "cache", "clean", "--force"]))
    #expect(npm.matchesResolved(tool: "npm", arguments: ["cache", "clean", "--force"]))
    #expect(!npm.matchesResolved(tool: "npm", arguments: ["cache", "clean", "--force", "--global"]))
}

@Test func onlyHTTPSURLsAreFetched() throws {
    try URLSessionRulesFetcher.requireHTTPS(try #require(URL(string: "https://ununu.app/rules/v1/rules.json")))
    try URLSessionRulesFetcher.requireHTTPS(try #require(URL(string: "HTTPS://ununu.app/rules.json")))
    for text in ["http://ununu.app/rules.json", "file:///tmp/rules.json", "ftp://ununu.app/rules.json"] {
        let url = try #require(URL(string: text))
        #expect(throws: RulesFetchError.notHTTPS(text)) { try URLSessionRulesFetcher.requireHTTPS(url) }
    }
}

@Test func errorDescriptionsSayWhatWentWrong() {
    #expect(RulesFetchError.notHTTPS("http://x").description.contains("http://x"))
    #expect(RulesFetchError.tooLarge(maxBytes: 5).description.contains("5 bytes"))
    #expect(!RulesFetchError.notHTTP.description.isEmpty)
    #expect(RuleLibraryError.invalid(["a", "b"]).description.hasSuffix("- a\n- b"))
    #expect(RuleLibraryError.requiresNewerApp(required: "2.0.0", running: "1.0.0").description.contains("2.0.0"))
    #expect(RuleLibraryError.malformedJSON("oops").description.contains("oops"))
    #expect(RulesSigning.SigningError.keyFileExists("/k").description.hasPrefix("/k"))
    #expect(RulesSigning.SigningError.writeFailed("disk").description.contains("disk"))
    #expect(!RulesSigning.SigningError.badPrivateKey.description.isEmpty)
    #expect(RulesSigning.SigningError.invalidLibrary("bad").description == "bad")
}

@Test func standardCacheDirectoryIsTheAppSupportFolder() {
    let folder = RulesUpdater.standardCacheDirectory
    #expect(folder.lastPathComponent == "Ununu")
    #expect(folder.deletingLastPathComponent().lastPathComponent == "Application Support")
}
