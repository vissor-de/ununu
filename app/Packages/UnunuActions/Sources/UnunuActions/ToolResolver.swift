// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import UnunuRules

/// Finds the tools a command step names, in a fixed list of folders. Never reads shell profiles, never starts a
/// login shell and never looks in the current directory.
public struct ToolResolver: Sendable {
    /// Absolute folders that exist, in search order.
    public let searchDirectories: [String]
    /// Where "~/" in AllowedCommands tool folders points, and the root of their absolute folders. The real home and
    /// "/" outside tests.
    public let home: String
    public let systemRoot: String

    /// `searchDirectories` nil means the defaults: Homebrew, the common per-user tool folders, the newest nvm node,
    /// then the system folders. Folders that do not exist are left out.
    public init(searchDirectories: [String]? = nil, home: String = ToolResolver.realHome, systemRoot: String = "/") {
        self.home = home
        self.systemRoot = systemRoot
        let candidates = searchDirectories ?? Self.defaultDirectories(home: home)
        var seen = Set<String>()
        self.searchDirectories = candidates.filter { directory in
            directory.hasPrefix("/") && Self.isDirectory(directory) && seen.insert(directory).inserted
        }
    }

    /// The absolute path of the first executable regular file named `tool` (a symlink to one is fine), or nil.
    public func resolve(_ tool: String) -> String? {
        guard !tool.isEmpty, !tool.contains("/"), tool != ".", tool != ".." else { return nil }
        for directory in searchDirectories {
            let path = (directory.hasSuffix("/") ? directory : directory + "/") + tool
            var info = stat()
            guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, access(path, X_OK) == 0 else { continue }
            return path
        }
        return nil
    }

    /// As `resolve`, but only in the search folders where `command` may be installed (AllowedCommands), so a tool
    /// of the same name in another folder is never picked.
    public func resolve(_ command: AllowedCommand) -> String? {
        for directory in searchDirectories where command.allowsDirectory(directory, home: home, systemRoot: systemRoot) {
            let path = directory + "/" + command.tool
            var info = stat()
            guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, access(path, X_OK) == 0 else { continue }
            return path
        }
        return nil
    }

    /// The folders joined with ":", used as PATH for commands so that npm finds node.
    public var pathEnvironment: String { searchDirectories.joined(separator: ":") }

    // MARK: Defaults

    /// The home folder from the user database, not from $HOME.
    public static var realHome: String {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir { return String(cString: dir) }
        return FileManager.default.homeDirectoryForCurrentUser.path
    }

    fileprivate static func defaultDirectories(home: String) -> [String] {
        var directories = [
            "/opt/homebrew/bin", "/usr/local/bin", home + "/.bun/bin", home + "/.cargo/bin", home + "/.volta/bin",
            home + "/.local/bin", home + "/Library/pnpm", home + "/.npm-global/bin", home + "/.docker/bin",
        ]
        if let nvm = newestNvmBin(home: home) { directories.append(nvm) }
        directories += ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        return directories
    }

    /// The bin folder of the highest version in ~/.nvm/versions/node, compared numerically ("v22.3.0" > "v9.11.2").
    fileprivate static func newestNvmBin(home: String) -> String? {
        let versions = home + "/.nvm/versions/node"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: versions) else { return nil }
        let newest = names.filter { !$0.hasPrefix(".") && isDirectory(versions + "/" + $0 + "/bin") }
            .max { compareVersions($0, $1) < 0 }
        return newest.map { versions + "/" + $0 + "/bin" }
    }

    /// Negative, zero or positive, comparing the numeric parts of two version names.
    fileprivate static func compareVersions(_ a: String, _ b: String) -> Int {
        func parts(_ s: String) -> [Int] {
            s.split(whereSeparator: { !$0.isNumber }).map { Int($0) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return a < b ? -1 : (a == b ? 0 : 1)
    }

    static func isDirectory(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}
