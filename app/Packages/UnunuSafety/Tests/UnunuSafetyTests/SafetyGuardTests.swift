// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import Testing
import UnunuFixtures
import UnunuRules
@testable import UnunuSafety

extension Tag {
    /// Uses real system tools (git, tail, sleep) or reads this Mac's real state (the process list).
    @Tag static var system: Self
}

extension Trait where Self == ConditionTrait {
    /// Goes with every `.tags(.system)`. `swift test` cannot filter by tag, so the tag marks the test and this leaves it
    /// out when UNUNU_SKIP_SYSTEM_TESTS=1, as CI sets it (CONTRIBUTING.md "Tests"). Without the variable it runs.
    static var unlessSystemSkipped: Self {
        .disabled(if: ProcessInfo.processInfo.environment["UNUNU_SKIP_SYSTEM_TESTS"] == "1",
                  "a .system test, and UNUNU_SKIP_SYSTEM_TESTS=1")
    }
}

// MARK: - Fixture

struct Fixture {
    let root: URL
    /// The fixture's creation date: ages in the fixture are relative to it.
    let now: Date
    /// Real paths (the temporary folder sits behind the /var symlink).
    let rootPath: String
    let home: String

    func path(_ relative: String) -> String { home + "/" + relative }

    func safetyGuard(gitPath: String = "/usr/bin/git") -> SafetyGuard {
        SafetyGuard(home: URL(fileURLWithPath: home), systemRoot: rootPath, gitPath: gitPath)
    }

    func makeFile(_ path: String, bytes: Int = 4096) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try Data(count: bytes).write(to: URL(fileURLWithPath: path))
    }

    /// Runs git in a fixture folder, ignoring the user's and the system's git configuration.
    func git(_ arguments: [String], in directory: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-c", "user.name=Ununu Test", "-c", "user.email=test@example.invalid",
                             "-c", "commit.gpgsign=false", "-C", directory] + arguments
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "git \(arguments.joined(separator: " ")) failed")
    }
}

func withFixture(_ body: (Fixture) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-safety-\(UUID().uuidString)")
    let manifest = try FixtureHome.build(at: root)
    defer { try? FixtureHome.remove(at: root) }
    let rootPath = SafetyGuard.realPath(root.path)
    try await body(Fixture(root: root, now: manifest.createdAt, rootPath: rootPath, home: rootPath + "/" + FixtureHome.homeName))
}

// MARK: - Rules and requests

private let nodeModulesMatch = RuleMatch.dirname(DirnameMatch(names: ["node_modules"], withinMarker: ["package.json"]))
private let leftoverMatch = RuleMatch.leftover(LeftoverMatch(generic: true))
private let downloadsMatch = RuleMatch.filetype(FiletypeMatch(folders: ["~/Documents"], extensions: []))

private func request(_ path: String, _ match: RuleMatch, safety: SafetyLevel = .review, method: RemovalMethod = .trash,
                     fullyReadable: Bool = true) -> RemovalRequest {
    RemovalRequest(path: path, ruleId: "test-rule", safety: safety, method: method, match: match, fullyReadable: fullyReadable)
}

private func pathMatch(_ paths: String...) -> RuleMatch { .path(PathMatch(paths: paths)) }

private func staleNodeModules(_ path: String) -> RemovalRequest {
    request(path, nodeModulesMatch, safety: .rebuildable, method: .delete)
}

// MARK: - Tests

@Test func personalDocumentIsDenied() async throws {
    try await withFixture { fx in
        let report = fx.path("Documents/Report.pages")
        for match in [downloadsMatch, leftoverMatch, pathMatch("~/Documents/*")] {
            #expect(fx.safetyGuard().check(request(report, match)) == .denied(.personalFolder))
        }
    }
}

@Test func staleNodeModulesInAProjectIsAllowed() async throws {
    try await withFixture { fx in
        let decision = fx.safetyGuard().check(staleNodeModules(fx.path("Desktop/projects/old-web/node_modules")))
        #expect(decision == .allowed)
        let result = RuleMatchResult(ruleId: "stale-node-modules", path: fx.path("Desktop/projects/old-web/node_modules"),
                                     kind: .folder, allocatedSize: 1, fileCount: 1, newestModification: nil, fullyReadable: true)
        let rule = Rule(id: "stale-node-modules", name: "n", category: .developer, explain: "e", after: "a",
                        safety: .rebuildable, stage: 1, source: "s", regenerate: "npm install", match: nodeModulesMatch,
                        action: RuleAction(preferred: .delete))
        #expect(fx.safetyGuard().check(RemovalRequest(result: result, rule: rule, method: .delete)) == .allowed)
    }
}

@Test func otherFoldersOfTheProjectAreNotMatches() async throws {
    try await withFixture { fx in
        let safetyGuard = fx.safetyGuard()
        #expect(safetyGuard.check(staleNodeModules(fx.path("Desktop/projects/old-web/src"))) == .denied(.notAMatchOfThisRule))
        #expect(safetyGuard.check(staleNodeModules(fx.path("Desktop/projects/old-web"))) == .denied(.notAMatchOfThisRule))
    }
}

@Test func markerIsCheckedAgainOnDisk() async throws {
    try await withFixture { fx in
        #expect(fx.safetyGuard().check(staleNodeModules(fx.path("Desktop/notes/node_modules"))) == .denied(.notAMatchOfThisRule))
    }
}

@Test func methodAndSafetyLevel() async throws {
    try await withFixture { fx in
        let cache = fx.path("Library/Caches/Homebrew")
        #expect(fx.safetyGuard().check(request(cache, pathMatch("~/Library/Caches/Homebrew"), safety: .safe, method: .delete))
            == .denied(.methodNotAllowed))
        #expect(fx.safetyGuard().check(request(cache, pathMatch("~/Library/Caches/Homebrew"), safety: .safe, method: .trash))
            == .allowed)
        #expect(fx.safetyGuard().check(request(cache, pathMatch("~/Library/Caches/Homebrew"), safety: .never))
            == .denied(.neverLevel))
        // Commands are not path removals.
        #expect(fx.safetyGuard().check(request(cache, pathMatch("~/Library/Caches/Homebrew"), safety: .safe, method: .command))
            == .allowed)
    }
}

@Test func symlinksAreDenied() async throws {
    try await withFixture { fx in
        let safetyGuard = fx.safetyGuard()
        #expect(safetyGuard.check(request(fx.path("Desktop/link-to-documents"), leftoverMatch)) == .denied(.symlink))
        #expect(safetyGuard.check(request(fx.path("Desktop/link-to-documents/Report.pages"), leftoverMatch)) == .denied(.symlink))
    }
}

@Test func unreadableIsDenied() async throws {
    try await withFixture { fx in
        let locked = request(fx.path("Library/Locked"), pathMatch("~/Library/Locked"), fullyReadable: false)
        #expect(fx.safetyGuard().check(locked) == .denied(.notFullyReadable))
    }
}

@Test func broadFoldersAreDenied() async throws {
    try await withFixture { fx in
        for path in [fx.path("Library"), fx.home, "/", fx.path("Desktop"), fx.path("Library/Caches"),
                     fx.rootPath + "/Library"] {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            #expect(fx.safetyGuard().check(request(path, leftoverMatch)) == .denied(.tooBroad), "\(path)")
        }
    }
}

@Test func outsideAllowedRootsIsDenied() async throws {
    try await withFixture { fx in
        let safetyGuard = fx.safetyGuard()
        #expect(safetyGuard.check(request(fx.rootPath + "/manifest.json", leftoverMatch)) == .denied(.outsideAllowedRoots))
        #expect(safetyGuard.check(request("/usr/bin/git", leftoverMatch)) == .denied(.outsideAllowedRoots))
        #expect(safetyGuard.check(request("/System/Library", leftoverMatch)) == .denied(.outsideAllowedRoots))
    }
}

@Test func protectedLocationsAreDenied() async throws {
    try await withFixture { fx in
        let cases = [
            ("Library/Keychains/test.db", "Keychains"),
            (".ssh/id_test", ".ssh"),
            ("Library/CloudStorage/Dropbox/a.txt", "CloudStorage"),
        ]
        for (relative, name) in cases {
            try fx.makeFile(fx.path(relative))
            #expect(fx.safetyGuard().check(request(fx.path(relative), leftoverMatch)) == .denied(.protectedLocation(name)))
        }
        try fx.makeFile(fx.rootPath + "/Library/Keychains/System.keychain")
        #expect(fx.safetyGuard().check(request(fx.rootPath + "/Library/Keychains/System.keychain", leftoverMatch))
            == .denied(.protectedLocation("Keychains")))
    }
}

@Test func mediaLibrariesAreDenied() async throws {
    try await withFixture { fx in
        let item = fx.path("Pictures/Photos Library.photoslibrary/x")
        try fx.makeFile(item)
        let rule = pathMatch("~/Pictures/Photos Library.photoslibrary")
        #expect(fx.safetyGuard().check(request(item, rule)) == .denied(.mediaLibrary))
        #expect(fx.safetyGuard().check(request(fx.path("Pictures/Photos Library.photoslibrary"), rule)) == .denied(.mediaLibrary))
    }
}

@Test func fixedPathRuleInPersonalFolder() async throws {
    try await withFixture { fx in
        try fx.makeFile(fx.path("Movies/CacheClip/a.bin"))
        let folder = fx.path("Movies/CacheClip")
        #expect(fx.safetyGuard().check(request(folder, pathMatch("~/Movies/CacheClip"))) == .allowed)
        #expect(fx.safetyGuard().check(request(folder + "/a.bin", pathMatch("~/Movies/CacheClip"))) == .allowed)
        #expect(fx.safetyGuard().check(request(folder, pathMatch("~/Movies/*"))) == .denied(.personalFolder))
        #expect(fx.safetyGuard().check(request(folder, pathMatch("~/Movies/Other"))) == .denied(.personalFolder))
    }
}

@Test(.tags(.system), .unlessSystemSkipped) func gitTrackedContentIsDenied() async throws {
    try await withFixture { fx in
        let project = fx.path("Desktop/projects/old-web")
        try fx.git(["init", "-q"], in: project)
        try fx.git(["add", "package.json"], in: project)
        try fx.git(["commit", "-q", "-m", "package.json"], in: project)
        let modules = project + "/node_modules"
        #expect(fx.safetyGuard().check(staleNodeModules(modules)) == .allowed)

        try fx.git(["add", "-f", "node_modules/pkg-00/index.js"], in: project)
        try fx.git(["commit", "-q", "-m", "tracked dependency"], in: project)
        #expect(fx.safetyGuard().check(staleNodeModules(modules)) == .denied(.gitTracked))

        let gitRule = RuleMatch.dirname(DirnameMatch(names: [".git"]))
        #expect(fx.safetyGuard().check(request(project + "/.git", gitRule, safety: .rebuildable, method: .delete))
            == .denied(.gitFolder))
    }
}

@Test(.tags(.system), .unlessSystemSkipped) func gitThatCannotRunDenies() async throws {
    try await withFixture { fx in
        let project = fx.path("Desktop/projects/old-web")
        try fx.git(["init", "-q"], in: project)
        let broken = fx.safetyGuard(gitPath: "/nonexistent/git")
        #expect(broken.check(staleNodeModules(project + "/node_modules")) == .denied(.gitUnverifiable))
        #expect(broken.check(staleNodeModules(fx.path("Desktop/projects/fresh-web/node_modules"))) == .allowed)
    }
}

@Test func missingPathsAndApps() async throws {
    try await withFixture { fx in
        #expect(fx.safetyGuard().check(request(fx.path("Library/Caches/gone"), leftoverMatch)) == .denied(.missing))
        #expect(fx.safetyGuard().check(request(fx.path("Applications/Figma.app"), leftoverMatch)) == .denied(.appBundle))
    }
}

@Test func systemLibraryLeftoverIsAllowed() async throws {
    try await withFixture { fx in
        let cache = fx.rootPath + "/Library/Caches/com.oldvendor.tool"
        try fx.makeFile(cache + "/data.bin")
        #expect(fx.safetyGuard().check(request(cache, leftoverMatch)) == .allowed)
    }
}

@Test(.tags(.system), .unlessSystemSkipped) func checkingChangesNothingOnDisk() async throws {
    try await withFixture { fx in
        let project = fx.path("Desktop/projects/old-web")
        try fx.git(["init", "-q"], in: project)
        try fx.git(["add", "package.json", "node_modules/pkg-00/index.js"], in: project)
        try fx.git(["commit", "-q", "-m", "files"], in: project)
        try fx.makeFile(fx.rootPath + "/Library/Caches/com.oldvendor.tool/data.bin")

        let before = snapshot(fx.root)
        let safetyGuard = fx.safetyGuard()
        let requests = [
            staleNodeModules(project + "/node_modules"),
            staleNodeModules(fx.path("Desktop/projects/fresh-web/node_modules")),
            staleNodeModules(fx.path("Desktop/notes/node_modules")),
            request(fx.path("Documents/Report.pages"), leftoverMatch),
            request(fx.path("Desktop/link-to-documents"), leftoverMatch),
            request(fx.path("Library/Locked"), leftoverMatch, fullyReadable: false),
            request(fx.path("Library/Caches/Homebrew"), pathMatch("~/Library/Caches/Homebrew")),
            request(fx.rootPath + "/Library/Caches/com.oldvendor.tool", leftoverMatch),
            request(fx.path("Applications/Figma.app"), leftoverMatch),
        ]
        let decisions = requests.map(safetyGuard.check)
        #expect(decisions.contains(.allowed) && decisions.contains(.denied(.gitTracked)))
        #expect(snapshot(fx.root) == before)
    }
}

// MARK: - Snapshot

struct Entry: Equatable {
    var size: Int64
    var seconds: Int
    var nanoseconds: Int
    var mode: mode_t
}

/// Size, modification date and mode of every entry under `root`, without following symlinks.
func snapshot(_ root: URL) -> [String: Entry] {
    var entries: [String: Entry] = [:]
    func visit(_ path: String) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return }
        entries[path] = Entry(size: Int64(st.st_size), seconds: st.st_mtimespec.tv_sec,
                              nanoseconds: st.st_mtimespec.tv_nsec, mode: st.st_mode)
        guard (st.st_mode & S_IFMT) == S_IFDIR,
              let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return }
        for name in names { visit(path + "/" + name) }
    }
    visit(root.path)
    #expect(entries.count > 100)
    return entries
}

// MARK: - Commands

/// A fake tool: an executable file at `<root>/<folder>/<tool>`, mode 0755.
private func fakeTool(_ fx: Fixture, folder: String, tool: String, mode: mode_t = 0o755) throws -> String {
    let path = fx.rootPath + folder + "/" + tool
    try fx.makeFile(path, bytes: 16)
    chmod(path, mode)
    return path
}

@Test func commandStepsAreCheckedByTheGuard() async throws {
    try await withFixture { fx in
        let guard_ = fx.safetyGuard()
        let npm = try fakeTool(fx, folder: "/opt/homebrew/bin", tool: "npm")
        #expect(guard_.checkCommand(tool: "npm", executable: npm, arguments: ["cache", "clean", "--force"]) == nil)

        // Not the exact command.
        #expect(guard_.checkCommand(tool: "npm", executable: npm, arguments: ["cache", "clean"]) == .commandNotAllowed)
        #expect(guard_.checkCommand(tool: "npm", executable: npm, arguments: ["cache", "clean", "--force", "-g"]) == .commandNotAllowed)
        #expect(guard_.checkCommand(tool: "brew", executable: npm, arguments: ["cleanup"]) == .commandNotAllowed)

        // A known command from a folder it is not expected in, a relative path, or a writable tool.
        let stray = try fakeTool(fx, folder: "/tmp/evil", tool: "npm")
        #expect(guard_.checkCommand(tool: "npm", executable: stray, arguments: ["cache", "clean", "--force"]) == .toolNotTrusted)
        #expect(guard_.checkCommand(tool: "npm", executable: "npm", arguments: ["cache", "clean", "--force"]) == .toolNotTrusted)
        let writable = try fakeTool(fx, folder: "/usr/local/bin", tool: "npm", mode: 0o777)
        #expect(guard_.checkCommand(tool: "npm", executable: writable, arguments: ["cache", "clean", "--force"]) == .toolNotTrusted)
        // xcrun only from /usr/bin, with a runtime identifier in its pattern.
        let xcrun = try fakeTool(fx, folder: "/usr/bin", tool: "xcrun")
        let id = "5A1B2C3D-0000-4E5F-8A9B-112233445566"
        #expect(guard_.checkCommand(tool: "xcrun", executable: xcrun, arguments: ["simctl", "runtime", "delete", id]) == nil)
        #expect(guard_.checkCommand(tool: "xcrun", executable: xcrun, arguments: ["simctl", "runtime", "delete", "all"]) == .commandNotAllowed)
        let homebrewXcrun = try fakeTool(fx, folder: "/opt/homebrew/bin", tool: "xcrun")
        #expect(guard_.checkCommand(tool: "xcrun", executable: homebrewXcrun, arguments: ["simctl", "runtime", "delete", id]) == .toolNotTrusted)
    }
}

@Test(.tags(.system), .unlessSystemSkipped) func gitMissingMeansUnverifiableWithoutAnyDialog() async throws {
    try await withFixture { fx in
        let project = fx.path("Desktop/projects/old-web")
        try fx.git(["init", "-q"], in: project)
        #expect(fx.safetyGuard(gitPath: "").check(staleNodeModules(project + "/node_modules")) == .denied(.gitUnverifiable))
        #expect(SafetyGuard.installedGit != "/usr/bin/git")
        let arguments = SafetyGuard.gitArguments(repository: project, relative: "node_modules")
        for setting in ["core.fsmonitor=false", "core.hooksPath=/dev/null"] { #expect(arguments.contains(setting)) }
        #expect(SafetyGuard.gitEnvironment(home: fx.home)["GIT_CONFIG_NOSYSTEM"] == "1")
    }
}

@Test func caseOnlyDifferenceIsNotASymlink() async throws {
    try await withFixture { fx in
        try fx.makeFile(fx.path("Library/Caches/SomeApp/a.bin"))
        let lower = fx.path("library/caches/someapp")
        let decision = fx.safetyGuard().check(request(lower, pathMatch("~/Library/Caches/SomeApp"), safety: .safe))
        #expect(decision == .allowed, "\(decision)")
    }
}

@Test func credentialAndPersonalDataStoresAreDenied() async throws {
    try await withFixture { fx in
        let cases = [
            (".git-credentials", ".git-credentials"), (".config/gh/hosts.yml", "gh"), (".config/op/config", "op"),
            (".pypirc", ".pypirc"), (".password-store/a.gpg", ".password-store"),
            ("Library/Containers/com.bitwarden.desktop/Data/x", "com.bitwarden.desktop"),
            ("Library/Application Support/AddressBook/x.abcddb", "AddressBook"), ("Library/Calendars/x.ics", "Calendars"),
            ("Library/Group Containers/group.com.apple.notes/NoteStore.sqlite", "group.com.apple.notes"),
        ]
        for (relative, name) in cases {
            try fx.makeFile(fx.path(relative))
            #expect(fx.safetyGuard().check(request(fx.path(relative), leftoverMatch)) == .denied(.protectedLocation(name)), "\(relative)")
            #expect(fx.safetyGuard().checkUserFile(fx.path(relative)) == .protectedLocation(name), "\(relative)")
        }
    }
}

@Test(.tags(.system), .unlessSystemSkipped) func largeFileGitCheck() async throws {
    try await withFixture { fx in
        let project = fx.path("Desktop/projects/old-web")
        try fx.git(["init", "-q"], in: project)
        try fx.makeFile(project + "/video.mov")
        #expect(fx.safetyGuard().checkUserFileGit(project + "/video.mov") == nil)
        try fx.git(["add", "video.mov"], in: project)
        try fx.git(["commit", "-q", "-m", "video"], in: project)
        #expect(fx.safetyGuard().checkUserFileGit(project + "/video.mov") == .gitTracked)
        #expect(fx.safetyGuard(gitPath: "").checkUserFileGit(project + "/video.mov") == .gitUnverifiable)
        try fx.makeFile(fx.path("Downloads/big.iso"))
        #expect(fx.safetyGuard().checkUserFileGit(fx.path("Downloads/big.iso")) == nil)
    }
}

@Test(.tags(.system), .unlessSystemSkipped) func openFilesAreFound() async throws {
    try await withFixture { fx in
        let file = fx.path("Downloads/open.bin")
        try fx.makeFile(file)
        #expect(OpenFiles.users(of: file, isFolder: false).isEmpty)  // this process is never counted
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        process.arguments = ["-f", file]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        // Poll until tail has opened the file; the deadline is only there so a broken run cannot hang.
        var reasons: [InUseReason] = []
        let deadline = Date().addingTimeInterval(10)
        while reasons.isEmpty && Date() < deadline {
            reasons = OpenFiles.users(of: file, isFolder: false)
            if reasons.isEmpty { usleep(20_000) }
        }
        #expect(reasons == [.processRunning(name: "tail")])
        #expect(OpenFiles.users(of: fx.path("Downloads"), isFolder: true) == [.processRunning(name: "tail")])
    }
}
