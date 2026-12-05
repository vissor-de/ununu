// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// One thing inside the fake home folder that tests can look up by `key`.
public struct FixtureItem: Codable, Sendable, Equatable {
    /// Stable id, such as "npm-cache".
    public let key: String
    /// Path relative to the fixture's home folder.
    public let path: String
    /// "file", "folder" or "symlink".
    public let kind: String
    /// Sum of logical file sizes under `path`. Hard links are counted each time.
    public let logicalBytes: Int64
    /// Age in days of the modification dates set on this item, relative to the manifest's `createdAt`.
    public let ageDays: Int
    /// One of: cleanable, notStale, markerMissing, leftover, installedApp, allowlisted, protected, special.
    public let expectation: String
    public let note: String

    public init(key: String, path: String, kind: String, logicalBytes: Int64, ageDays: Int, expectation: String, note: String) {
        self.key = key
        self.path = path
        self.kind = kind
        self.logicalBytes = logicalBytes
        self.ageDays = ageDays
        self.expectation = expectation
        self.note = note
    }
}

public struct FixtureTotals: Codable, Sendable, Equatable {
    /// Every regular file counted, hard links counted each time. Excludes the sparse file.
    public let logicalBytes: Int64
    /// Each inode counted once. Excludes the sparse file.
    public let uniqueBytes: Int64
    /// Number of inodes that have more than one hard link.
    public let hardLinkGroups: Int

    public init(logicalBytes: Int64, uniqueBytes: Int64, hardLinkGroups: Int) {
        self.logicalBytes = logicalBytes
        self.uniqueBytes = uniqueBytes
        self.hardLinkGroups = hardLinkGroups
    }
}

public struct FixtureManifest: Codable, Sendable {
    public let root: String
    /// `root + "/home"`.
    public let home: String
    public let createdAt: Date
    public let items: [FixtureItem]
    public let totals: FixtureTotals

    public init(root: String, home: String, createdAt: Date, items: [FixtureItem], totals: FixtureTotals) {
        self.root = root
        self.home = home
        self.createdAt = createdAt
        self.items = items
        self.totals = totals
    }

    /// The item with this key, if any.
    public func item(_ key: String) -> FixtureItem? {
        items.first { $0.key == key }
    }

    /// Absolute URL of an item.
    public func url(for item: FixtureItem) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent(item.path)
    }
}

public enum FixtureError: Error, CustomStringConvertible, Equatable {
    case unsafeRoot(String)
    case rootNotEmpty(String)
    case notAFixture(String)
    case io(String)

    public var description: String {
        switch self {
        case .unsafeRoot(let p): "Refusing to use \(p): it is the home folder, a parent of it, or too close to /."
        case .rootNotEmpty(let p): "Refusing to build at \(p): it exists and is not an empty folder."
        case .notAFixture(let p): "Refusing to remove \(p): it has no .ununu-fixture marker."
        case .io(let m): m
        }
    }
}
