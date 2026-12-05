// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation

/// Builds and removes a fake home folder for tests and the command-line demos.
///
/// Layout: `<root>/.ununu-fixture` (marker), `<root>/manifest.json`, `<root>/home/`.
public struct FixtureHome: Sendable {
    public static let markerName = ".ununu-fixture"
    public static let manifestName = "manifest.json"
    public static let homeName = "home"

    /// Relative path of the sparse file, excluded from the totals.
    static let sparsePath = "Library/Caches/sparse.bin"
    static let lockedPath = "Library/Locked"

    /// Builds the fixture at `root`, which must not exist or be an empty folder.
    @discardableResult
    public static func build(at root: URL, now: Date = Date()) throws -> FixtureManifest {
        let rootURL = root.standardizedFileURL
        try checkSafe(rootURL)

        let fm = FileManager.default
        var st = stat()
        if lstat(rootURL.path, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFDIR,
                  try fm.contentsOfDirectory(atPath: rootURL.path).isEmpty
            else { throw FixtureError.rootNotEmpty(rootURL.path) }
        } else {
            try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        }

        // Marker first, so a half-built fixture can still be removed.
        try Data().write(to: rootURL.appendingPathComponent(markerName))

        let home = rootURL.appendingPathComponent(homeName)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)

        let builder = Builder(home: home, now: now)
        try builder.populate()
        let manifest = try builder.finish(root: rootURL)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: rootURL.appendingPathComponent(manifestName))
        return manifest
    }

    /// Removes a fixture. Refuses unless `<root>/.ununu-fixture` exists. Never follows symlinks.
    public static func remove(at root: URL) throws {
        let rootURL = root.standardizedFileURL
        try checkSafe(rootURL)

        var st = stat()
        guard lstat(rootURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            throw FixtureError.notAFixture(rootURL.path)
        }
        let marker = rootURL.appendingPathComponent(markerName).path
        guard lstat(marker, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            throw FixtureError.notAFixture(rootURL.path)
        }

        let locked = rootURL.appendingPathComponent(homeName).appendingPathComponent(lockedPath).path
        if lstat(locked, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR {
            chmod(locked, 0o755)
        }
        // removeItem deletes symlinks themselves and does not descend through them.
        try FileManager.default.removeItem(at: rootURL)
    }

    fileprivate static func checkSafe(_ url: URL) throws {
        let path = url.path
        guard url.pathComponents.count >= 3 else { throw FixtureError.unsafeRoot(path) }

        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let homePaths = Set([home.path, home.resolvingSymlinksInPath().path])
        let rootPaths = Set([path, url.resolvingSymlinksInPath().path])
        for r in rootPaths {
            if r == "/" { throw FixtureError.unsafeRoot(path) }
            for h in homePaths where r == h || h.hasPrefix(r + "/") {
                throw FixtureError.unsafeRoot(path)
            }
        }
    }
}
