// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation

/// Expands rule path patterns against the real file system. Read-only: it only lists directories and lstats entries.
///
/// - "~/" expands to the context's home, with symlinks in the home path itself resolved once.
/// - `*` matches any run of characters inside one component, `?` exactly one character, and `**` as a whole
///   component zero or more directories, at most `maxRecursiveDepth` below the point where it appears.
/// - `*`, `?` and `**` never match a name starting with "." unless the pattern component starts with ".".
/// - Symlinks are never a match and never descended into, also for literal components.
/// - Unreadable directories are skipped silently.
enum Glob {
    fileprivate static let maxRecursiveDepth = 8

    /// Standardized absolute paths, sorted, without duplicates and without paths inside another result.
    static func expand(_ patterns: [String], home: URL) -> [String] {
        let homePath = realPath(home.standardizedFileURL.path)
        var found = Set<String>()
        for pattern in patterns {
            let absolute: String
            if pattern.hasPrefix("~/") {
                absolute = homePath + "/" + pattern.dropFirst(2)
            } else if pattern.hasPrefix("/") {
                absolute = pattern
            } else {
                continue
            }
            let components = absolute.split(separator: "/").map(String.init).filter { $0 != "." }
            guard !components.contains("..") else { continue }
            expand(base: "/", components[...], into: &found)
        }
        return outermost(found)
    }

    /// Keeps only paths that are not inside another path of the set. Sorted.
    static func outermost(_ paths: Set<String>) -> [String] {
        paths.sorted().filter { path in
            var parent = (path as NSString).deletingLastPathComponent
            while parent != "/" && !parent.isEmpty {
                if paths.contains(parent) { return false }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return !(path != "/" && paths.contains("/"))
        }
    }

    // MARK: - Expansion

    private static func expand(base: String, _ components: ArraySlice<String>, into found: inout Set<String>) {
        guard let component = components.first else {
            found.insert(base)
            return
        }
        let rest = components.dropFirst()

        if component == "**" {
            for directory in directoriesBelow(base, depth: maxRecursiveDepth) {
                expand(base: directory, rest, into: &found)
            }
            return
        }

        let candidates: [String]
        if isWildcard(component) {
            candidates = list(base).filter { matches(name: $0, pattern: component) }.map { join(base, $0) }
        } else {
            candidates = [join(base, component)]
        }
        for candidate in candidates {
            switch fileType(candidate) {
            case .directory:
                expand(base: candidate, rest, into: &found)
            case .regular where rest.isEmpty:
                found.insert(candidate)
            default:
                continue  // missing, symlink, special file, or a file with components left
            }
        }
    }

    /// `base` itself plus every non-hidden real directory below it, up to `depth` levels.
    private static func directoriesBelow(_ base: String, depth: Int) -> [String] {
        var result = [base]
        var level = [base]
        for _ in 0..<depth {
            var next: [String] = []
            for directory in level {
                for name in list(directory) where !name.hasPrefix(".") {
                    let path = join(directory, name)
                    if fileType(path) == .directory { next.append(path) }
                }
            }
            if next.isEmpty { break }
            result += next
            level = next
        }
        return result
    }

    // MARK: - Pattern matching

    fileprivate static func isWildcard(_ component: String) -> Bool {
        component.contains("*") || component.contains("?")
    }

    /// Shell-style match of one name against one component with `*` and `?`.
    static func matches(name: String, pattern: String) -> Bool {
        if name.hasPrefix(".") && !pattern.hasPrefix(".") { return false }
        let n = Array(name), p = Array(pattern)
        var ni = 0, pi = 0
        var star = -1, starName = 0
        while ni < n.count {
            if pi < p.count && (p[pi] == "?" || (p[pi] != "*" && p[pi] == n[ni])) {
                ni += 1; pi += 1
            } else if pi < p.count && p[pi] == "*" {
                star = pi; starName = ni; pi += 1
            } else if star >= 0 {
                pi = star + 1; starName += 1; ni = starName
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == "*" { pi += 1 }
        return pi == p.count
    }

    // MARK: - File system

    enum EntryType { case directory, regular, other }

    static func fileType(_ path: String) -> EntryType? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        switch st.st_mode & S_IFMT {
        case S_IFDIR: return .directory
        case S_IFREG: return .regular
        default: return .other
        }
    }

    /// Entry names, or none when the directory cannot be read.
    static func list(_ directory: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
    }

    static func join(_ base: String, _ name: String) -> String {
        base == "/" ? "/" + name : base + "/" + name
    }

    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
