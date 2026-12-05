// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuScan

/// Finds what path and filetype rules match on disk. Read-only: never reads file contents, never writes,
/// moves or deletes anything; the only file contents it reads are installed apps' Info.plist files.
public enum RuleMatcher {
    /// Expands patterns against a home folder. Replaceable in tests to simulate failures.
    typealias Expander = @Sendable (_ patterns: [String], _ home: URL) throws -> [String]

    static let defaultExpander: Expander = { patterns, home in Glob.expand(patterns, home: home) }

    /// Files inside a filetype folder are searched this many levels deep (1 = directly inside).
    fileprivate static let filetypeSearchDepth = 3
    /// Tree depth kept below each project root when looking for dirname matches.
    fileprivate static let projectRetainDepth = 12

    /// Called with each project root right before it is walked. Tests only.
    typealias RootObserver = @Sendable (String) -> Void

    public static func match(_ rule: Rule, context: MatchContext) async throws -> [RuleMatchResult] {
        try await match(rule, context: context, expand: defaultExpander)
    }

    public static func matchAll(_ library: RuleLibrary, context: MatchContext,
                                progress: (@Sendable (String) -> Void)? = nil) async throws -> MatchReport {
        try await matchAll(library, context: context, progress: progress, expand: defaultExpander)
    }

    /// Like `matchAll(_:context:progress:)`, and calls `rulesFinished` each time a rule, or a batch of rules that
    /// share one walk (leftover rules, dirname rules), is done, with the results those rules found. Progress only:
    /// the report is the same.
    public static func matchAll(_ library: RuleLibrary, context: MatchContext,
                                rulesFinished: @escaping @Sendable (MatchProgress) -> Void) async throws -> MatchReport {
        try await matchAll(library, context: context, progress: nil, expand: defaultExpander, rulesFinished: rulesFinished)
    }

    // MARK: - Engine

    static func matchAll(_ library: RuleLibrary, context: MatchContext, progress: (@Sendable (String) -> Void)?,
                         expand: Expander, rootWalked: RootObserver? = nil,
                         rulesFinished: (@Sendable (MatchProgress) -> Void)? = nil) async throws -> MatchReport {
        let started = Date()
        var results: [RuleMatchResult] = []
        var errors: [RuleError] = []
        var dirnamesDone = false, leftoversDone = false
        var completed = 0
        func finished(_ ruleIds: [String], _ found: [RuleMatchResult]) {
            completed += ruleIds.count
            rulesFinished?(MatchProgress(finishedRuleIds: ruleIds, results: found, rulesCompleted: completed,
                                         rulesTotal: library.rules.count))
        }

        // One rule after another: each folder walk already uses all performance cores.
        for rule in library.rules {
            try Task.checkCancellation()
            switch rule.match {
            case .leftover:
                // All leftover rules share one app inventory and one listing, run where the first one appears.
                if leftoversDone { continue }
                leftoversDone = true
                let leftoverRules = library.rules.filter { if case .leftover = $0.match { true } else { false } }
                for leftoverRule in leftoverRules { progress?(leftoverRule.id) }
                let outcome = try await LeftoverMatcher.match(leftoverRules, neverLeftover: library.neverLeftover,
                                                              context: context)
                let found = flagAdmin(outcome.results)
                results += found
                errors += outcome.errors
                finished(leftoverRules.map(\.id), found)
                continue
            case .dirname:
                // All dirname rules share one walk of each project root, run where the first one appears.
                if dirnamesDone { continue }
                dirnamesDone = true
                let dirnameRules = library.rules.filter { if case .dirname = $0.match { true } else { false } }
                for dirnameRule in dirnameRules { progress?(dirnameRule.id) }
                let outcome = try await matchDirnames(dirnameRules, context: context, rootWalked: rootWalked)
                let found = flagAdmin(outcome.results)
                results += found
                errors += outcome.errors
                finished(dirnameRules.map(\.id), found)
                continue
            case .path, .filetype:
                break
            }
            progress?(rule.id)
            var found: [RuleMatchResult] = []
            do {
                found = try await match(rule, context: context, expand: expand)  // flagged inside
                results += found
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                errors.append(RuleError(ruleId: rule.id, message: String(describing: error)))
            }
            finished([rule.id], found)
        }
        try Task.checkCancellation()

        results.sort { a, b in
            if a.allocatedSize != b.allocatedSize { return a.allocatedSize > b.allocatedSize }
            if a.path != b.path { return a.path < b.path }
            return a.ruleId < b.ruleId
        }
        let ruleOrder = library.rules.map(\.id)
        let overlaps = overlaps(in: results, ruleOrder: ruleOrder)
        return MatchReport(results: onePerPath(results, ruleOrder: ruleOrder), unsupportedRuleIds: [], errors: errors,
                           overlaps: overlaps,
                           duration: Date().timeIntervalSince(started))
    }

    /// Each pattern expands on its own so `select` sees only that pattern's matches; the union is then cut to
    /// outermost paths.
    fileprivate static func expandPaths(_ match: PathMatch, home: URL, expand: Expander) throws -> [String] {
        if match.select == .all { return try expand(match.paths, home) }
        var found = Set<String>()
        for pattern in match.paths {
            found.formUnion(match.selecting(try expand([pattern], home)))
        }
        return Glob.outermost(found)
    }

    /// One rule on its own. A leftover rule matched alone does not see the library's neverLeftover list.
    static func match(_ rule: Rule, context: MatchContext, expand: Expander) async throws -> [RuleMatchResult] {
        flagAdmin(try await matchUnflagged(rule, context: context, expand: expand))
    }

    /// Sets `requiresAdmin` from access(2) on each result's parent folder.
    fileprivate static func flagAdmin(_ results: [RuleMatchResult]) -> [RuleMatchResult] {
        results.map { result in
            var flagged = result
            let parent = (result.path as NSString).deletingLastPathComponent
            flagged.requiresAdmin = access(parent, W_OK) != 0
            return flagged
        }
    }

    private static func matchUnflagged(_ rule: Rule, context: MatchContext, expand: Expander) async throws -> [RuleMatchResult] {
        let found: [RuleMatchResult]
        switch rule.match {
        case .path(let match):
            found = try await matchPaths(try expandPaths(match, home: context.home, expand: expand), ruleId: rule.id)
        case .filetype(let match):
            found = try matchFiletype(match, folders: try expand(match.folders, context.home), ruleId: rule.id, now: context.now)
        case .dirname:
            let outcome = try await matchDirnames([rule], context: context, rootWalked: nil)
            if let error = outcome.errors.first { throw RuleMatchFailed(message: error.message) }
            return outcome.results
        case .leftover:
            let outcome = try await LeftoverMatcher.match([rule], neverLeftover: [], context: context)
            if let error = outcome.errors.first { throw RuleMatchFailed(message: error.message) }
            return outcome.results
        }
        return found.filter { $0.allocatedSize >= rule.minSize }
    }

    // MARK: - Path

    private static func matchPaths(_ paths: [String], ruleId: String) async throws -> [RuleMatchResult] {
        var results: [RuleMatchResult] = []
        // Files also linked from outside the match are shared: removing the match would not free them.
        let walker = DirectoryWalker(options: ScanOptions(retainDepth: 0, countExternalLinksAsShared: true))
        for path in paths {
            try Task.checkCancellation()
            switch Glob.fileType(path) {
            case .directory:
                let scan = try await walker.scan(URL(fileURLWithPath: path))
                let root = scan.root
                results.append(RuleMatchResult(
                    ruleId: ruleId, path: path, kind: .folder, allocatedSize: root.allocatedSize,
                    sharedElsewhereBytes: root.sharedElsewhereBytes, fileCount: root.fileCount,
                    newestModification: root.newestModification, fullyReadable: root.fullyReadable))
            case .regular:
                if let file = fileInfo(path) {
                    results.append(fileResult(ruleId: ruleId, path: path, file))
                }
            default:
                continue  // gone since expansion, or not a file or folder
            }
        }
        return results
    }

    // MARK: - Dirname

    fileprivate struct RuleMatchFailed: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    /// Walks every project root once and matches all `rules` (dirname rules) in the resulting trees.
    /// Only the outermost match counts: nothing inside a matched folder is looked at, for any rule.
    fileprivate static func matchDirnames(_ rules: [Rule], context: MatchContext,
                              rootWalked: RootObserver?) async throws -> (results: [RuleMatchResult], errors: [RuleError]) {
        let dirnames: [(rule: Rule, match: DirnameMatch)] = rules.compactMap { rule in
            if case .dirname(let match) = rule.match { (rule, match) } else { nil }
        }
        guard !dirnames.isEmpty else { return ([], []) }

        let options = ScanOptions(
            retainDepth: projectRetainDepth,
            markerFileNames: Set(dirnames.flatMap(\.match.withinMarker)),
            collapsedNames: Set(dirnames.flatMap(\.match.names)),
            countExternalLinksAsShared: true)
        let walker = DirectoryWalker(options: options)
        var results: [RuleMatchResult] = []
        var errors: [RuleError] = []

        // The walker standardizes its root (/private/var becomes /var); results use the root as given.
        var scannedRoot = "", givenRoot = ""
        func resultPath(_ path: String) -> String {
            path == scannedRoot ? givenRoot : givenRoot + path.dropFirst(scannedRoot.count)
        }

        func visit(_ parent: ScanNode) {
            for child in parent.children {
                let matching = dirnames.filter { entry in
                    entry.match.names.contains(child.name)
                        && (entry.match.withinMarker.isEmpty || !parent.markers.isDisjoint(with: entry.match.withinMarker))
                }
                guard !matching.isEmpty else {
                    visit(child)
                    continue
                }
                for entry in matching where child.allocatedSize >= entry.rule.minSize {
                    results.append(RuleMatchResult(
                        ruleId: entry.rule.id, path: resultPath(child.path), kind: .folder, allocatedSize: child.allocatedSize,
                        sharedElsewhereBytes: child.sharedElsewhereBytes, fileCount: child.fileCount,
                        newestModification: child.newestModification, fullyReadable: child.fullyReadable,
                        projectPath: resultPath(parent.path), projectNewestModification: parent.newestModification))
                }
            }
        }

        for root in projectRoots(context) {
            try Task.checkCancellation()
            rootWalked?(root)
            do {
                let tree = try await walker.scan(URL(fileURLWithPath: root)).root
                (scannedRoot, givenRoot) = (tree.path, root)
                visit(tree)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                errors += dirnames.map { RuleError(ruleId: $0.rule.id, message: "project root \(root): \(error)") }
            }
        }
        return (results, errors)
    }

    /// The project roots that exist as real directories, outermost only, sorted.
    static func projectRoots(_ context: MatchContext) -> [String] {
        let home = Glob.realPath(context.home.standardizedFileURL.path)
        var roots = Set<String>()
        for root in context.projectRoots ?? AreaMap.defaultProjectRoots {
            var path: String
            if root == "~" {
                path = home
            } else if root.hasPrefix("~/") {
                path = home + "/" + root.dropFirst(2)
            } else if root.hasPrefix("/") {
                path = root
            } else {
                continue
            }
            let components = path.split(separator: "/").filter { $0 != "." }
            guard !components.contains("..") else { continue }
            path = "/" + components.joined(separator: "/")
            if Glob.fileType(path) == .directory { roots.insert(path) }
        }
        return Glob.outermost(roots)
    }

    // MARK: - Filetype

    private static func matchFiletype(_ match: FiletypeMatch, folders: [String], ruleId: String,
                                      now: Date) throws -> [RuleMatchResult] {
        let extensions = Set(match.extensions.map { $0.lowercased() })
        let cutoff = match.olderThanDays.map { now.addingTimeInterval(-Double($0) * 86_400) }
        var results: [RuleMatchResult] = []

        func search(_ directory: String, level: Int) throws {
            try Task.checkCancellation()
            for name in Glob.list(directory).sorted() where !name.hasPrefix(".") {
                let path = Glob.join(directory, name)
                switch Glob.fileType(path) {
                case .directory:
                    if level < filetypeSearchDepth && !name.lowercased().hasSuffix(".app") {
                        try search(path, level: level + 1)
                    }
                case .regular:
                    if !extensions.isEmpty && !extensions.contains((name as NSString).pathExtension.lowercased()) { continue }
                    guard let file = fileInfo(path) else { continue }
                    if let cutoff {
                        guard let modified = file.modified, modified <= cutoff else { continue }
                    }
                    if let minFileSize = match.minFileSize, file.allocatedSize < minFileSize { continue }
                    results.append(fileResult(ruleId: ruleId, path: path, file))
                default:
                    continue  // symlinks and special files
                }
            }
        }

        for folder in folders where Glob.fileType(folder) == .directory {
            try search(folder, level: 1)
        }
        return results
    }

    // MARK: - Files

    private struct FileInfo {
        var allocatedSize: Int64
        var modified: Date?
    }

    private static func fileInfo(_ path: String) -> FileInfo? {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .contentModificationDateKey])
        else { return nil }
        return FileInfo(allocatedSize: Int64(values.totalFileAllocatedSize ?? 0), modified: values.contentModificationDate)
    }

    private static func fileResult(ruleId: String, path: String, _ file: FileInfo) -> RuleMatchResult {
        RuleMatchResult(ruleId: ruleId, path: path, kind: .file, allocatedSize: file.allocatedSize,
                        sharedElsewhereBytes: 0, fileCount: 1, newestModification: file.modified, fullyReadable: true)
    }

    // MARK: - Overlaps

    /// Every pair of results of different rules where one path is equal to or inside the other.
    /// For equal paths the rule that comes first in the library is the outer one.
    /// One result per path: when two rules found the exact same path, the rule that comes first in the library keeps
    /// it. The overlap is still recorded. Nested paths are left alone. Keeps the order of `results`.
    fileprivate static func onePerPath(_ results: [RuleMatchResult], ruleOrder: [String]) -> [RuleMatchResult] {
        let order = Dictionary(ruleOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var winner: [String: RuleMatchResult] = [:]
        for result in results {
            if let current = winner[result.path],
               (order[current.ruleId] ?? Int.max) <= (order[result.ruleId] ?? Int.max) { continue }
            winner[result.path] = result
        }
        return results.filter { winner[$0.path] == $0 }
    }

    static func overlaps(in results: [RuleMatchResult], ruleOrder: [String]) -> [MatchOverlap] {
        let order = Dictionary(ruleOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var byPath: [String: [RuleMatchResult]] = [:]
        for result in results { byPath[result.path, default: []].append(result) }

        var found: [MatchOverlap] = []
        for inner in results {
            var candidate = inner.path
            while true {
                for outer in byPath[candidate] ?? [] where outer.ruleId != inner.ruleId {
                    if candidate == inner.path && (order[outer.ruleId] ?? 0) > (order[inner.ruleId] ?? 0) { continue }
                    found.append(MatchOverlap(outerRuleId: outer.ruleId, outerPath: outer.path,
                                              innerRuleId: inner.ruleId, innerPath: inner.path))
                }
                if candidate == "/" { break }
                candidate = (candidate as NSString).deletingLastPathComponent
            }
        }
        return found.sorted {
            ($0.outerPath, $0.innerPath, $0.outerRuleId, $0.innerRuleId) < ($1.outerPath, $1.innerPath, $1.outerRuleId, $1.innerRuleId)
        }
    }
}
