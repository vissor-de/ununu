// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import Testing
@testable import UnunuFixtures

// MARK: - Helpers

private func freshRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("ununu-fixture-test-\(UUID().uuidString)")
}

/// Builds a fixture in a fresh temp folder and always removes it afterwards.
private func withFixture(now: Date = Date(), _ body: (URL, FixtureManifest) throws -> Void) throws {
    let root = freshRoot()
    defer { try? FixtureHome.remove(at: root) }
    let manifest = try FixtureHome.build(at: root, now: now)
    try body(root, manifest)
}

private func lstatOf(_ path: String) -> stat? {
    var st = stat()
    return lstat(path, &st) == 0 ? st : nil
}

private func fileType(_ st: stat) -> mode_t { st.st_mode & S_IFMT }

/// Makes the locked folder readable, so tests can look inside.
private func unlock(_ manifest: FixtureManifest) {
    chmod(manifest.home + "/" + FixtureHome.lockedPath, 0o755)
}

/// Every regular file under `path`, relative to it. Does not follow symlinks.
private func regularFiles(under path: String, prefix: String = "") throws -> [String] {
    guard let st = lstatOf(path) else { return [] }
    switch fileType(st) {
    case S_IFREG: return [prefix]
    case S_IFDIR:
        return try FileManager.default.contentsOfDirectory(atPath: path).sorted().flatMap { child in
            try regularFiles(under: path + "/" + child, prefix: prefix.isEmpty ? child : prefix + "/" + child)
        }
    default: return []
    }
}

private func modificationDate(_ path: String) -> Date? {
    guard let st = lstatOf(path) else { return nil }
    return Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
}

// MARK: - Tests

@Test func everyItemExistsWithItsKind() throws {
    try withFixture { _, manifest in
        #expect(manifest.items.count > 30)
        #expect(Set(manifest.items.map(\.key)).count == manifest.items.count, "keys must be unique")
        for item in manifest.items {
            let st = try #require(lstatOf(manifest.home + "/" + item.path), "\(item.key) missing at \(item.path)")
            let expected: mode_t = switch item.kind {
            case "file": S_IFREG
            case "folder": S_IFDIR
            case "symlink": S_IFLNK
            default: 0
            }
            #expect(fileType(st) == expected, "\(item.key) should be a \(item.kind)")
        }
        #expect(FileManager.default.fileExists(atPath: manifest.root + "/" + FixtureHome.markerName))
        #expect(FileManager.default.fileExists(atPath: manifest.root + "/" + FixtureHome.manifestName))
    }
}

@Test func pnpmLinksShareInodesWithStore() throws {
    try withFixture { _, manifest in
        let store = try #require(manifest.item("pnpm-store"))
        let app = try #require(manifest.item("pnpm-app"))
        for i in 0..<30 {
            let a = try #require(lstatOf(manifest.home + "/" + store.path + "/" + Builder.pnpmStoreFile(i)))
            let b = try #require(lstatOf(manifest.home + "/" + app.path + "/" + Builder.pnpmLinkFile(i)))
            #expect(a.st_ino == b.st_ino && a.st_dev == b.st_dev, "link \(i) is not a hard link")
            #expect(a.st_nlink == 2)
        }
        #expect(manifest.totals.hardLinkGroups == 30)
    }
}

@Test func totalsMatchAWalkOfHome() throws {
    try withFixture { _, manifest in
        unlock(manifest)
        var logical: Int64 = 0, unique: Int64 = 0
        var seen = Set<String>()
        for rel in try regularFiles(under: manifest.home) where rel != FixtureHome.sparsePath {
            let st = try #require(lstatOf(manifest.home + "/" + rel))
            logical += Int64(st.st_size)
            if seen.insert("\(st.st_dev):\(st.st_ino)").inserted { unique += Int64(st.st_size) }
        }
        #expect(unique == manifest.totals.uniqueBytes)
        #expect(logical == manifest.totals.logicalBytes)
        #expect(logical - unique == 30 * 128 * 1024, "the 30 pnpm files are counted twice in logical, once in unique")
        #expect(manifest.totals.logicalBytes < 60 * 1024 * 1024, "fixture must stay under 60 MB logical")
    }
}

@Test func sparseFileAllocatesAlmostNothing() throws {
    try withFixture { _, manifest in
        let item = try #require(manifest.item("sparse-file"))
        #expect(item.logicalBytes == 1_073_741_824)
        let values = try manifest.url(for: item).resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
        #expect(values.fileSize == 1_073_741_824)
        let allocated = try #require(values.totalFileAllocatedSize)
        #expect(allocated < 1024 * 1024)
    }
}

@Test func agesAreSet() throws {
    try withFixture { _, manifest in
        let day: TimeInterval = 86_400
        let old = try #require(modificationDate(manifest.home + "/Desktop/projects/old-web/node_modules"))
        let fresh = try #require(modificationDate(manifest.home + "/Desktop/projects/fresh-web/node_modules"))
        #expect(Date().timeIntervalSince(old) >= 59 * day)
        #expect(Date().timeIntervalSince(fresh) <= 3 * day)
    }
}

@Test func buildRefusesUnsafeRoots() throws {
    let fm = FileManager.default
    let nonEmpty = freshRoot()
    try fm.createDirectory(at: nonEmpty, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: nonEmpty) }
    try Data("keep me".utf8).write(to: nonEmpty.appendingPathComponent("file.txt"))

    #expect(throws: FixtureError.self) { try FixtureHome.build(at: nonEmpty) }
    #expect(try fm.contentsOfDirectory(atPath: nonEmpty.path) == ["file.txt"], "refused build must not write anything")

    #expect(throws: FixtureError.self) { try FixtureHome.build(at: fm.homeDirectoryForCurrentUser) }
    #expect(throws: FixtureError.self) { try FixtureHome.build(at: URL(fileURLWithPath: "/")) }
    #expect(throws: FixtureError.self) { try FixtureHome.build(at: URL(fileURLWithPath: "/Users")) }
}

@Test func removeRefusesWithoutMarkerAndRemovesRealFixture() throws {
    let fm = FileManager.default
    let plain = freshRoot()
    try fm.createDirectory(at: plain, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: plain) }
    try Data("keep me".utf8).write(to: plain.appendingPathComponent("file.txt"))

    #expect(throws: FixtureError.self) { try FixtureHome.remove(at: plain) }
    #expect(fm.fileExists(atPath: plain.appendingPathComponent("file.txt").path))

    let root = freshRoot()
    defer { if fm.fileExists(atPath: root.path) { try? FixtureHome.remove(at: root) } }
    let manifest = try FixtureHome.build(at: root)
    let locked = try #require(lstatOf(manifest.home + "/" + FixtureHome.lockedPath))
    #expect(locked.st_mode & 0o777 == 0, "locked folder should be 000 before remove")
    try FixtureHome.remove(at: root)
    #expect(!fm.fileExists(atPath: root.path))
}

@Test func buildsAreByteIdentical() throws {
    let now = Date()
    let rootA = freshRoot(), rootB = freshRoot()
    defer {
        try? FixtureHome.remove(at: rootA)
        try? FixtureHome.remove(at: rootB)
    }
    let a = try FixtureHome.build(at: rootA, now: now)
    let b = try FixtureHome.build(at: rootB, now: now)
    unlock(a)
    unlock(b)

    #expect(a.items.map(\.key) == b.items.map(\.key))
    #expect(a.totals == b.totals)

    var paths = Set<String>()
    for item in a.items where item.kind != "symlink" {
        let files = try regularFiles(under: a.home + "/" + item.path)
        let filesB = try regularFiles(under: b.home + "/" + item.path)
        #expect(files == filesB, "\(item.key) has different files")
        for f in files { paths.insert(f.isEmpty ? item.path : item.path + "/" + f) }
    }

    for rel in paths.sorted() {
        let pa = a.home + "/" + rel, pb = b.home + "/" + rel
        if rel == FixtureHome.sparsePath {
            #expect(lstatOf(pa)?.st_size == lstatOf(pb)?.st_size)
            let ha = try FileHandle(forReadingFrom: URL(fileURLWithPath: pa))
            let hb = try FileHandle(forReadingFrom: URL(fileURLWithPath: pb))
            defer { try? ha.close(); try? hb.close() }
            #expect(try ha.read(upToCount: 4096) == hb.read(upToCount: 4096))
            continue
        }
        let da = try Data(contentsOf: URL(fileURLWithPath: pa))
        let db = try Data(contentsOf: URL(fileURLWithPath: pb))
        #expect(da == db, "\(rel) differs")
    }
}

@Test func removeDoesNotFollowSymlinks() throws {
    let fm = FileManager.default
    let outside = freshRoot()
    try fm.createDirectory(at: outside, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: outside) }
    try Data("outside".utf8).write(to: outside.appendingPathComponent("keep.txt"))

    let root = freshRoot()
    defer { if fm.fileExists(atPath: root.path) { try? FixtureHome.remove(at: root) } }
    let manifest = try FixtureHome.build(at: root)
    try fm.createSymbolicLink(atPath: manifest.home + "/Desktop/link-outside", withDestinationPath: outside.path)

    try FixtureHome.remove(at: root)
    #expect(!fm.fileExists(atPath: root.path))
    #expect(fm.fileExists(atPath: outside.appendingPathComponent("keep.txt").path))
}

@Test func manifestOnDiskDecodes() throws {
    try withFixture { root, manifest in
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: root.appendingPathComponent(FixtureHome.manifestName))
        let decoded = try decoder.decode(FixtureManifest.self, from: data)
        #expect(decoded.items == manifest.items)
        #expect(decoded.totals == manifest.totals)
        #expect(decoded.home == decoded.root + "/home")
    }
}

@Test func errorTextsNameThePath() {
    #expect(FixtureError.unsafeRoot("/Users").description.contains("/Users"))
    #expect(FixtureError.rootNotEmpty("/tmp/x").description.contains("/tmp/x"))
    #expect(FixtureError.notAFixture("/tmp/y").description.contains("/tmp/y"))
    #expect(FixtureError.notAFixture("/tmp/y").description.contains(FixtureHome.markerName))
    #expect(FixtureError.io("disk full").description == "disk full")
}

@Test func unknownItemKeyIsNil() throws {
    try withFixture { _, manifest in
        #expect(manifest.item("no-such-item") == nil)
        let item = try #require(manifest.items.first)
        #expect(manifest.url(for: item).path == manifest.home + "/" + item.path)
    }
}
