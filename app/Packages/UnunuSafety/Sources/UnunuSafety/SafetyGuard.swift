// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import os
import UnunuRules

// The hard deny list and the final pre-removal guard, docs/04-safety-model.md "Never touched".
// Compiled into the app: nothing in rules.json can switch any of it off.

/// The last line of defence before anything is removed.
///
/// Every removal in UnunuActions must call `check` immediately before touching the path, and must not touch it
/// unless the answer is `.allowed`. The guard only reads metadata and runs `git ls-files`; it never writes, moves or
/// deletes anything.
public struct SafetyGuard: Sendable {
    /// Real path of the home folder.
    public let home: String
    /// Real path of the system root ("/" on a real Mac).
    public let systemRoot: String
    public let gitPath: String

    fileprivate static let gitTimeout: TimeInterval = 10
    fileprivate static let gitSearchLevels = 12

    fileprivate static let personalFolders = ["Desktop", "Documents", "Pictures", "Movies", "Music"]
    fileprivate static let mediaLibrarySuffixes = [".photoslibrary", ".musiclibrary", ".tvlibrary", ".aplibrary", ".fcpbundle"]
    fileprivate static let tooBroadInHome = [
        "Library", "Library/Application Support", "Library/Caches", "Library/Preferences", "Library/Containers",
        "Library/Group Containers", "Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music",
    ]
    fileprivate static let tooBroadInSystemRoot = ["/Library", "/Library/Application Support", "/Library/Caches"]
    fileprivate static let tooBroadAbsolute = ["/", "/Applications", "/Users", "/Users/Shared"]
    fileprivate static let sharedRoot = "/Users/Shared"

    /// Relative to the home folder ("~/...") or absolute under the system root ("/Library/...").
    fileprivate static let protectedLocations = [
        "~/Library/Keychains", "/Library/Keychains", "~/Library/Mail", "~/Library/Messages",
        "~/Library/Containers/com.apple.mail", "~/Library/Mobile Documents", "~/Library/CloudStorage",
        // Device backups get their own review rule later; their files are never removed directly.
        "~/Library/Application Support/MobileSync/Backup",
        "~/.ssh", "~/.gnupg", "~/.aws", "~/.kube", "~/.config/gcloud", "~/.docker/config.json", "~/.netrc", "~/.npmrc",
        "~/Library/Application Support/1Password", "~/Library/Group Containers/2BUA8C4S2C.com.1password",
        "~/Library/Application Support/Bitwarden", "~/Library/Safari", "~/Library/Cookies",
        // Credential stores and password managers.
        "~/.git-credentials", "~/.config/gh", "~/.config/op", "~/.cargo/credentials", "~/.cargo/credentials.toml",
        "~/.pypirc", "~/.gem/credentials", "~/.password-store",
        "~/Library/Application Support/KeePassXC", "~/Library/Containers/com.bitwarden.desktop",
        "~/Library/Containers/com.agilebits.onepassword7", "~/Library/Group Containers/2BUA8C4S2C.com.agilebits",
        // Contacts, calendars, notes and reminders.
        "~/Library/Application Support/AddressBook", "~/Library/Calendars",
        "~/Library/Group Containers/group.com.apple.notes", "~/Library/Group Containers/group.com.apple.reminders",
        "~/Library/Reminders",
    ]

    /// `gitPath` nil means the real git of the active developer directory (`SafetyGuard.installedGit`), never the
    /// /usr/bin/git shim, which asks to install the Command Line Tools when they are missing.
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, systemRoot: String = "/",
                gitPath: String? = nil) {
        self.home = Self.realPath(Self.normalize(home.path))
        self.systemRoot = Self.realPath(Self.normalize(systemRoot))
        self.gitPath = gitPath ?? Self.installedGit ?? ""
    }

    /// The deny list for one file the user picked by hand (Large files): it must exist, not be a symlink nor be
    /// reached through one, not be an `.app`, not be too broad, lie inside the home folder, and not be in a protected
    /// location, a media library or a `.git` folder. Personal folders and rule matching do not apply: there is no rule.
    /// Read-only; nil when nothing denies it.
    public func checkUserFile(_ path: String) -> DenyReason? {
        var st = stat()
        guard lstat(Self.normalize(path), &st) == 0 else { return .missing }
        if (st.st_mode & S_IFMT) == S_IFLNK { return .symlink }
        guard let path = Self.canonical(Self.normalize(path)) else { return .symlink }
        if path.lowercased().hasSuffix(".app") { return .appBundle }
        if tooBroad.contains(path) { return .tooBroad }
        guard Self.isInside(path, home) else { return .outsideAllowedRoots }
        for location in Self.protectedLocations where Self.isSameOrInside(path, resolve(location)) {
            return .protectedLocation((location as NSString).lastPathComponent)
        }
        let components = path.split(separator: "/").map(String.init)
        if components.contains(where: { component in Self.mediaLibrarySuffixes.contains { component.lowercased().hasSuffix($0) } }) {
            return .mediaLibrary
        }
        if components.contains(".git") { return .gitFolder }
        return nil
    }

    /// For Large files: `.gitTracked` when git tracks the file (or anything inside a folder item), `.gitUnverifiable`
    /// when it is inside a repository git could not check, nil when it is in no repository or is untracked. The same
    /// git rule a clean's final check uses (docs/04 "Git repositories' tracked content").
    public func checkUserFileGit(_ path: String) -> DenyReason? {
        let path = Self.normalize(path)
        guard let repository = nearestRepository(path, root: home) else { return nil }
        switch gitTracked(path, repository: repository) {
        case .some(true): return .gitTracked
        case .some(false): return nil
        case .none: return .gitUnverifiable
        }
    }

    /// Checks in a fixed order; the first failure wins.
    public func check(_ request: RemovalRequest) -> GuardDecision {
        // a. Method
        if request.safety == .never { return .denied(.neverLevel) }
        switch request.method {
        case .command: return .allowed  // not a path removal; commands are checked by checkCommand right before they run
        case .delete where request.safety != .rebuildable: return .denied(.methodNotAllowed)
        case .delete, .trash: break
        }

        // b. Existence and form
        var st = stat()
        guard lstat(Self.normalize(request.path), &st) == 0 else { return .denied(.missing) }
        if (st.st_mode & S_IFMT) == S_IFLNK { return .denied(.symlink) }
        // Every later check compares against the path as it is on disk, case included.
        guard let path = Self.canonical(Self.normalize(request.path)) else { return .denied(.symlink) }
        if path.lowercased().hasSuffix(".app") { return .denied(.appBundle) }

        // c. Readability
        if !request.fullyReadable { return .denied(.notFullyReadable) }

        // d. Too broad
        if tooBroad.contains(path) { return .denied(.tooBroad) }

        // e. Allowed roots
        guard let root = allowedRoot(of: path) else { return .denied(.outsideAllowedRoots) }

        // f. Protected locations
        for location in Self.protectedLocations {
            let protected = resolve(location)
            if Self.isSameOrInside(path, protected) {
                return .denied(.protectedLocation((location as NSString).lastPathComponent))
            }
        }

        // g. Media libraries
        let components = path.split(separator: "/").map(String.init)
        if components.contains(where: { component in
            Self.mediaLibrarySuffixes.contains { component.lowercased().hasSuffix($0) }
        }) {
            return .denied(.mediaLibrary)
        }

        // h. Personal folders
        for folder in Self.personalFolders {
            let personal = home + "/" + folder
            guard Self.isInside(path, personal) else { continue }
            switch request.match {
            case .dirname(let match):
                if !dirnameStillMatches(path, match) { return .denied(.notAMatchOfThisRule) }
            case .path(let match):
                if !pathRuleCovers(path, personalFolder: personal, patterns: match.paths) { return .denied(.personalFolder) }
            case .filetype, .leftover:
                return .denied(.personalFolder)
            }
        }

        // i. Git
        if components.contains(".git") { return .denied(.gitFolder) }
        if let repo = nearestRepository(path, root: root) {
            switch gitTracked(path, repository: repo) {
            case .some(true): return .denied(.gitTracked)
            case .none: return .denied(.gitUnverifiable)
            case .some(false): break
            }
        }
        return .allowed
    }

    /// The check UnunuActions runs immediately before each item, never a cached decision: `check`, then the in-use
    /// checks on a fresh process list and fresh modification dates.
    ///
    /// Fresh dates come from the item itself, its project folder and the project's direct entries (one listing, no
    /// walk); the newer of the stored and fresh dates counts.
    ///
    /// Not for simulator runtimes: they are removed by command (`xcrun simctl runtime delete`), which is checked where
    /// commands run. A runtime-like path given here is always reported in use.
    ///
    /// `ignoringFolderDates`: folders whose own date is not read because the running clean itself removed entries
    /// from them (removing `.next` changes the project folder's date). Their direct entries are still read.
    public func finalCheck(_ request: RemovalRequest, result: RuleMatchResult, rule: Rule, now: Date = Date(),
                           ignoringFolderDates: Set<String> = []) async -> GuardDecision {
        // The checks read the disk and may wait up to gitTimeout for git, so they run on a dispatch queue, never on a
        // thread of the cooperative pool.
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: finalCheckBlocking(request, result: result, rule: rule, now: now,
                                                                  ignoringFolderDates: ignoringFolderDates))
            }
        }
    }

    private func finalCheckBlocking(_ request: RemovalRequest, result: RuleMatchResult, rule: Rule, now: Date,
                                    ignoringFolderDates: Set<String>) -> GuardDecision {
        let decision = check(request)
        guard decision == .allowed else { return decision }

        let fresh = Self.freshDates(result, ignoringFolderDates: ignoringFolderDates)
        let snapshot = SystemSnapshot(processes: SystemSnapshotter.processes(), takenAt: now)
        switch InUseChecker(snapshot: snapshot, now: now).state(for: fresh, rule: rule) {
        case .free: return .allowed
        case .inUse(let reasons): return .denied(.inUse(reasons))
        }
    }

    // MARK: - Commands

    /// The check before a command step runs: the command must be one of AllowedCommands exactly (placeholders filled
    /// in with values their pattern accepts), and `executable` must be that tool, in a folder that command may be
    /// installed in, a plain executable file (a symlink to one is fine) that no other user can write.
    /// Read-only; nil when nothing denies it.
    public func checkCommand(tool: String, executable: String, arguments: [String]) -> DenyReason? {
        guard let allowed = AllowedCommands.entry(tool: tool, arguments: arguments) else { return .commandNotAllowed }
        let path = Self.normalize(executable)
        guard executable.hasPrefix("/"), (path as NSString).lastPathComponent == tool,
              allowed.allowsDirectory((path as NSString).deletingLastPathComponent, home: home, systemRoot: systemRoot)
        else { return .toolNotTrusted }
        var link = stat(), target = stat()
        guard lstat(path, &link) == 0, stat(path, &target) == 0 else { return .toolNotTrusted }
        let linkType = link.st_mode & S_IFMT
        guard linkType == S_IFREG || linkType == S_IFLNK, target.st_mode & S_IFMT == S_IFREG,
              access(path, X_OK) == 0, target.st_mode & (S_IWGRP | S_IWOTH) == 0 else { return .toolNotTrusted }
        return nil
    }

    // MARK: - Fresh dates

    /// The newer of the stored and fresh lstat dates of the item, its project folder and the project's direct
    /// entries (one listing, no walk). Folders in `ignoringFolderDates` (normalised here) keep their stored date.
    public static func freshDates(_ result: RuleMatchResult, ignoringFolderDates: Set<String> = []) -> RuleMatchResult {
        var fresh = result
        fresh.newestModification = newer(result.newestModification, modificationDate(result.path))
        if let project = result.projectPath {
            let ignored = Set(ignoringFolderDates.map(normalize))
            var projectDate = result.projectNewestModification
            if !ignored.contains(normalize(project)) {
                projectDate = newer(projectDate, modificationDate(project))
            }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: project)) ?? [] {
                projectDate = newer(projectDate, modificationDate(project + "/" + name))
            }
            fresh.projectNewestModification = projectDate
        }
        return fresh
    }

    /// lstat modification date, never following a symlink.
    static func modificationDate(_ path: String) -> Date? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000)
    }

    static func newer(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case let (a?, b?): max(a, b)
        default: a ?? b
        }
    }

    // MARK: - Roots

    private var tooBroad: Set<String> {
        var set = Set(Self.tooBroadAbsolute)
        set.insert(home)
        for relative in Self.tooBroadInHome { set.insert(home + "/" + relative) }
        for absolute in Self.tooBroadInSystemRoot { set.insert(resolve(absolute)) }
        return set
    }

    /// The allowed root holding `path`: the home folder, systemRoot/Library or /Users/Shared.
    private func allowedRoot(of path: String) -> String? {
        [home, resolve("/Library"), Self.sharedRoot].first { Self.isInside(path, $0) }
    }

    /// "~/..." under the home folder, "/..." under the system root.
    private func resolve(_ location: String) -> String {
        if location.hasPrefix("~/") { return home + "/" + location.dropFirst(2) }
        return systemRoot == "/" ? location : systemRoot + location
    }

    // MARK: - Rule exceptions in personal folders

    /// The folder's name is one of the rule's names and, when markers are set, one is next to it now.
    private func dirnameStillMatches(_ path: String, _ match: DirnameMatch) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard match.names.contains(name) else { return false }
        guard !match.withinMarker.isEmpty else { return true }
        let parent = (path as NSString).deletingLastPathComponent
        var st = stat()
        return match.withinMarker.contains { lstat(parent + "/" + $0, &st) == 0 }
    }

    /// A pattern that names a fixed folder right below the personal folder (no wildcard in that component, no "**")
    /// and whose expansion is `path` or contains it.
    private func pathRuleCovers(_ path: String, personalFolder: String, patterns: [String]) -> Bool {
        let pathComponents = path.split(separator: "/").map(String.init)
        let personalCount = personalFolder.split(separator: "/").count
        for pattern in patterns where pattern.hasPrefix("~/") {
            let expanded = home + "/" + pattern.dropFirst(2)
            let components = expanded.split(separator: "/").map(String.init).filter { $0 != "." }
            guard components.count > personalCount,
                  "/" + components.prefix(personalCount).joined(separator: "/") == personalFolder,
                  !Self.isWildcard(components[personalCount]),
                  !components.contains("**"),
                  pathComponents.count >= components.count
            else { continue }
            if zip(components, pathComponents).allSatisfy({ Self.componentMatches(name: $1, pattern: $0) }) { return true }
        }
        return false
    }

    fileprivate static func isWildcard(_ component: String) -> Bool { component.contains("*") || component.contains("?") }

    /// `*` and `?` inside one component; neither matches a leading "." unless the pattern starts with ".".
    fileprivate static func componentMatches(name: String, pattern: String) -> Bool {
        guard isWildcard(pattern) else { return name == pattern }
        if name.hasPrefix(".") && !pattern.hasPrefix(".") { return false }
        let n = Array(name), p = Array(pattern)
        var ni = 0, pi = 0, star = -1, mark = 0
        while ni < n.count {
            if pi < p.count && (p[pi] == "?" || (p[pi] != "*" && p[pi] == n[ni])) {
                ni += 1; pi += 1
            } else if pi < p.count && p[pi] == "*" {
                star = pi; mark = ni; pi += 1
            } else if star >= 0 {
                pi = star + 1; mark += 1; ni = mark
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == "*" { pi += 1 }
        return pi == p.count
    }

    // MARK: - Git

    /// The nearest folder at or above `path` (up to 12 levels, not above `root`) that has a ".git" entry.
    private func nearestRepository(_ path: String, root: String) -> String? {
        var candidate = path
        for _ in 0...Self.gitSearchLevels {
            guard Self.isSameOrInside(candidate, root) else { return nil }
            var st = stat()
            if lstat(candidate + "/.git", &st) == 0 { return candidate }
            if candidate == root { return nil }
            candidate = (candidate as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// True when `git ls-files` lists anything at or inside `path`; nil when git could not answer.
    ///
    /// The repository is untrusted: git runs with a fixed environment, no system or global config, no hooks and no
    /// fsmonitor, so nothing in the repository's own config can start a program.
    private func gitTracked(_ path: String, repository: String) -> Bool? {
        guard !gitPath.isEmpty else { return nil }
        let relative = path == repository ? "." : String(path.dropFirst(repository.count + 1))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gitPath)
        process.arguments = Self.gitArguments(repository: repository, relative: relative)
        process.environment = Self.gitEnvironment(home: home)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        // Read while git runs, so a long listing cannot fill the pipe and stall it.
        let received = OSAllocatedUnfairLock(initialState: 0)
        output.fileHandleForReading.readabilityHandler = { handle in
            let count = handle.availableData.count
            received.withLock { $0 += count }
        }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            return nil
        }
        if finished.wait(timeout: .now() + Self.gitTimeout) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 1)
            output.fileHandleForReading.readabilityHandler = nil
            return nil
        }
        output.fileHandleForReading.readabilityHandler = nil
        let rest = output.fileHandleForReading.readDataToEndOfFile().count
        guard process.terminationStatus == 0 else { return nil }
        return received.withLock { $0 } + rest > 0
    }

    /// `-c` overrides that switch off everything a repository's config could use to run a program while listing.
    static func gitArguments(repository: String, relative: String) -> [String] {
        ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.untrackedCache=false",
         "-c", "protocol.allow=never", "-C", repository, "ls-files", "-z", "--", relative]
    }

    /// A fixed environment: never the app's own, so no GIT_* or DYLD_* variable reaches git.
    static func gitEnvironment(home: String) -> [String: String] {
        ["PATH": "/usr/bin:/bin", "HOME": home, "LANG": "en_US.UTF-8", "GIT_OPTIONAL_LOCKS": "0",
         "GIT_TERMINAL_PROMPT": "0", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"]
    }

    /// The git binary of the active developer directory (Xcode or the Command Line Tools), found without starting
    /// the /usr/bin shims: nil when neither is installed, so items inside repositories are refused (gitUnverifiable)
    /// instead of macOS asking to install the tools.
    public static let installedGit: String? = {
        var candidates: [String] = []
        if let developer = activeDeveloperDirectory() { candidates.append(developer + "/usr/bin/git") }
        candidates += ["/Library/Developer/CommandLineTools/usr/bin/git",
                       "/Applications/Xcode.app/Contents/Developer/usr/bin/git"]
        return candidates.first { access($0, X_OK) == 0 }
    }()

    /// The target of /var/db/xcode_select_link, as `xcode-select -p` prints it, read without starting a process.
    fileprivate static func activeDeveloperDirectory() -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let count = readlink("/var/db/xcode_select_link", &buffer, buffer.count - 1)
        guard count > 0 else { return nil }
        return String(decoding: buffer.prefix(count), as: UTF8.self)
    }

    // MARK: - Paths

    /// `path` as it is on disk: the same file with its stored case, when no component on the way is a symlink.
    /// Nil when a component is a symlink (or the path cannot be resolved), since then it is reached through one.
    fileprivate static func canonical(_ path: String) -> String? {
        let real = realPath(path)
        if real == path { return path }
        guard real.lowercased() == path.lowercased() || real.precomposedStringWithCanonicalMapping.lowercased()
            == path.precomposedStringWithCanonicalMapping.lowercased() else { return nil }
        var prefix = ""
        var st = stat()
        for component in path.split(separator: "/") {
            prefix += "/" + component
            guard lstat(prefix, &st) == 0, (st.st_mode & S_IFMT) != S_IFLNK else { return nil }
        }
        return real
    }

    /// Absolute, without empty or "." components, ".." applied, no trailing slash.
    static func normalize(_ path: String) -> String {
        var components: [Substring] = []
        for component in path.split(separator: "/") where component != "." {
            if component == ".." { if !components.isEmpty { components.removeLast() } } else { components.append(component) }
        }
        return "/" + components.joined(separator: "/")
    }

    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func isInside(_ path: String, _ folder: String) -> Bool {
        folder == "/" ? path != "/" : path.hasPrefix(folder + "/")
    }

    static func isSameOrInside(_ path: String, _ folder: String) -> Bool {
        path == folder || isInside(path, folder)
    }
}
