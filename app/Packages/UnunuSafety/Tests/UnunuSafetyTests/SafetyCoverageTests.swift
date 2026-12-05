// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuRules
@testable import UnunuSafety

// The deny list under case mismatches, untrusted repository config, fresh dates, runtime mapping and UI texts.
// Fixture helpers are in SafetyGuardTests.swift.

private let anyLeftover = RuleMatch.leftover(LeftoverMatch(generic: true))

private func leftoverRequest(_ path: String) -> RemovalRequest {
    RemovalRequest(path: path, ruleId: "test-rule", safety: .review, method: .trash, match: anyLeftover, fullyReadable: true)
}

// MARK: - Case mismatches

@Test func caseMismatchedPathsAreDeniedAsTheRealPath() async throws {
    try await withFixture { fx in
        try fx.makeFile(fx.path("Library/Keychains/login.db"))
        try fx.makeFile(fx.path(".ssh/id_test"))
        let safetyGuard = fx.safetyGuard()

        #expect(safetyGuard.check(leftoverRequest(fx.path("library/keychains/login.db"))) == .denied(.protectedLocation("Keychains")))
        #expect(safetyGuard.check(leftoverRequest(fx.path("LIBRARY/KEYCHAINS"))) == .denied(.protectedLocation("Keychains")))
        #expect(safetyGuard.check(leftoverRequest(fx.path(".SSH/id_test"))) == .denied(.protectedLocation(".ssh")))
        #expect(safetyGuard.check(leftoverRequest(fx.path("library/caches"))) == .denied(.tooBroad))
        #expect(safetyGuard.check(leftoverRequest(fx.path("documents/Report.pages"))) == .denied(.personalFolder))

        #expect(safetyGuard.checkUserFile(fx.path("Library/keychains/login.db")) == .protectedLocation("Keychains"))
        #expect(safetyGuard.checkUserFile(fx.path(".Ssh/id_test")) == .protectedLocation(".ssh"))
    }
}

// MARK: - Untrusted repository config

/// Runs `git` (a real binary, never the /usr/bin shim) in `directory` with no user or system config.
private func runGit(_ git: String, _ arguments: [String], in directory: String, home: String) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: git)
    process.arguments = ["-c", "user.name=Ununu Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false",
                         "-C", directory] + arguments
    process.environment = ["PATH": "/usr/bin:/bin", "HOME": home, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

@Test(.tags(.system), .unlessSystemSkipped, .enabled(if: SafetyGuard.installedGit != nil, "needs the git of Xcode or the Command Line Tools"))
func repositoryConfigNeverStartsAProgram() async throws {
    let git = try #require(SafetyGuard.installedGit)
    try await withFixture { fx in
        let project = fx.path("Desktop/projects/old-web")
        for arguments in [["init", "-q"], ["add", "package.json", "node_modules/pkg-00/index.js"], ["commit", "-q", "-m", "files"]] {
            try #require(try runGit(git, arguments, in: project, home: fx.home) == 0, "git \(arguments)")
        }

        // A program that leaves a marker when anything starts it, offered every way a repository config can.
        let marker = fx.rootPath + "/repository-program-ran"
        let program = fx.rootPath + "/evil.sh"
        try Data("#!/bin/sh\necho ran >> '\(marker)'\nexit 0\n".utf8).write(to: URL(fileURLWithPath: program))
        chmod(program, 0o755)
        let hooks = fx.rootPath + "/evil-hooks"
        try FileManager.default.createDirectory(atPath: hooks, withIntermediateDirectories: true)
        for hook in ["pre-commit", "post-checkout", "post-index-change", "fsmonitor-watchman", "reference-transaction"] {
            try FileManager.default.copyItem(atPath: program, toPath: hooks + "/" + hook)
            try FileManager.default.copyItem(atPath: program, toPath: project + "/.git/hooks/" + hook)
        }
        let config = """

            [core]
            \tfsmonitor = \(program)
            \thooksPath = \(hooks)
            \tuntrackedCache = true
            \tpager = \(program)
            \tsshCommand = \(program)
            [alias]
            \tls-files = !\(program)
            """
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: project + "/.git/config"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(config.utf8))
        try handle.close()

        let safetyGuard = fx.safetyGuard(gitPath: git)
        let modules = RemovalRequest(path: project + "/node_modules", ruleId: "stale-node-modules", safety: .rebuildable,
                                     method: .delete, match: .dirname(DirnameMatch(names: ["node_modules"], withinMarker: ["package.json"])),
                                     fullyReadable: true)
        // git still answers (the tracked file is found), and nothing the repository names ran.
        #expect(safetyGuard.check(modules) == .denied(.gitTracked))
        #expect(safetyGuard.checkUserFileGit(project + "/package.json") == .gitTracked)
        #expect(safetyGuard.checkUserFileGit(project + "/src") == nil)
        #expect(!FileManager.default.fileExists(atPath: marker))
    }
}

// MARK: - Fresh dates

@Test func freshDatesTakeTheNewerOfStoredAndDisk() throws {
    let folder = SafetyGuard.realPath(FileManager.default.temporaryDirectory.path) + "/ununu-fresh-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: folder) }
    let project = folder + "/web", item = project + "/node_modules"
    try FileManager.default.createDirectory(atPath: item, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: URL(fileURLWithPath: project + "/package.json"))
    let itemDate = Date(timeIntervalSince1970: 946_684_800)        // 2000
    let entryDate = Date(timeIntervalSince1970: 978_307_200)       // 2001
    let projectDate = Date(timeIntervalSince1970: 1_009_843_200)   // 2002
    try FileManager.default.setAttributes([.modificationDate: itemDate], ofItemAtPath: item)
    try FileManager.default.setAttributes([.modificationDate: entryDate], ofItemAtPath: project + "/package.json")
    try FileManager.default.setAttributes([.modificationDate: projectDate], ofItemAtPath: project)

    let old = Date(timeIntervalSince1970: 1_000)
    let stored = RuleMatchResult(ruleId: "r", path: item, kind: .folder, allocatedSize: 1, fileCount: 1, newestModification: old,
                                 fullyReadable: true, projectPath: project, projectNewestModification: old)
    let fresh = SafetyGuard.freshDates(stored)
    #expect(fresh.newestModification == itemDate)
    #expect(fresh.projectNewestModification == projectDate)

    // A folder whose own date is ignored still has its direct entries read.
    let ignoring = SafetyGuard.freshDates(stored, ignoringFolderDates: [project + "/"])
    #expect(ignoring.projectNewestModification == entryDate)

    // Stored dates newer than the disk are kept, and other fields are untouched.
    let future = Date(timeIntervalSince1970: 4_000_000_000)
    var newer = stored
    newer.newestModification = future
    newer.projectNewestModification = future
    let kept = SafetyGuard.freshDates(newer)
    #expect(kept.newestModification == future && kept.projectNewestModification == future)
    #expect(kept.path == item && kept.allocatedSize == 1)

    // Without a project only the item's own date is read.
    let alone = SafetyGuard.freshDates(RuleMatchResult(ruleId: "r", path: item, kind: .folder, allocatedSize: 1, fileCount: 1,
                                                       newestModification: nil, fullyReadable: true))
    #expect(alone.newestModification == itemDate)
    #expect(alone.projectNewestModification == nil)
}

// MARK: - Runtime mapping

@Test func runtimesCoveringAPath() {
    let base = "/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime"
    let a = SimulatorRuntime(identifier: "A", platform: "iOS", version: "17.5", path: base + "/a.asset")
    let b = SimulatorRuntime(identifier: "B", platform: "iOS", version: "18.0", path: base + "/b.asset/")
    let unplaced = SimulatorRuntime(identifier: "C", platform: "iOS", version: "18.2")
    let checker = InUseChecker(snapshot: SystemSnapshot(runtimes: [a, b, unplaced]), now: Date())

    #expect(checker.runtimes(covering: base + "/a.asset") == [a])
    #expect(checker.runtimes(covering: base + "/a.asset/AssetData/Runtime.dmg") == [a])
    #expect(checker.runtimes(covering: base + "/b.asset") == [b])
    #expect(checker.runtimes(covering: base) == [a, b])
    #expect(checker.runtimes(covering: base + "/") == [a, b])
    #expect(checker.runtimes(covering: base + "/a.assets").isEmpty)
    #expect(checker.runtimes(covering: "/Library/Caches").isEmpty)
}

// MARK: - Texts

@Test func everyDenyReasonHasItsOwnText() {
    let reasons: [DenyReason] = [
        .protectedLocation("Keychains"), .personalFolder, .mediaLibrary, .gitFolder, .gitTracked, .gitUnverifiable, .symlink,
        .outsideAllowedRoots, .tooBroad, .notFullyReadable, .missing, .appBundle, .methodNotAllowed, .neverLevel,
        .notAMatchOfThisRule, .commandNotAllowed, .toolNotTrusted, .inUse([.processRunning(name: "npm")]),
    ]
    let texts = reasons.map(\.plainText)
    #expect(texts.allSatisfy { !$0.isEmpty })
    #expect(Set(texts).count == texts.count)
    #expect(DenyReason.protectedLocation("Keychains").plainText.contains("Keychains"))
    #expect(DenyReason.inUse([.processRunning(name: "npm"), .appRunning(name: "Xcode")]).plainText == "npm is running; Xcode is open")
}

@Test func inUseReasonTexts() {
    #expect(InUseReason.appRunning(name: "Xcode").plainText == "Xcode is open")
    #expect(InUseReason.processRunning(name: "npm").plainText == "npm is running")
    #expect(InUseReason.workingInProject(processName: "node", pid: 1).plainText == "node is working in this project")
    #expect(InUseReason.recentlyChanged(days: -1).plainText == "Change date unknown")
    #expect(InUseReason.recentlyChanged(days: 0).plainText == "Changed today")
    #expect(InUseReason.recentlyChanged(days: 1).plainText == "Changed 1 day ago")
    #expect(InUseReason.recentlyChanged(days: 2).plainText == "Changed 2 days ago")
    #expect(InUseReason.newestRuntime(platform: "iOS", version: "18.2").plainText == "Newest iOS runtime (18.2)")
    #expect(InUseReason.newestRuntime(platform: "unknown", version: "unknown").plainText
        == "Could not be matched to a simulator runtime")
    #expect(InUseReason.runtimeBooted(platform: "iOS", version: "17.5").plainText == "Used by a running simulator")
}
