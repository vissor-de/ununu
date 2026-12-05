// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation

// MARK: - Deterministic content

/// SplitMix64, used so files are incompressible and identical on every run.
private struct SplitMix64 {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    /// Seeds from a string with 64-bit FNV-1a.
    init(path: String) {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in path.utf8 {
            h ^= UInt64(b)
            h = h &* 0x0000_0100_0000_01b3
        }
        state = h
    }

    fileprivate mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    fileprivate static func bytes(count: Int, seedPath: String) -> Data {
        precondition(count % 8 == 0)
        var rng = SplitMix64(path: seedPath)
        var data = Data(count: count)
        data.withUnsafeMutableBytes { raw in
            let words = raw.bindMemory(to: UInt64.self)
            for i in 0..<words.count { words[i] = rng.next().littleEndian }
        }
        return data
    }
}

// MARK: - Builder

final class Builder {
    fileprivate static let KB = 1024
    static let MB = 1024 * 1024

    let home: URL
    let now: Date
    let fm = FileManager.default

    private struct PendingItem {
        let key, path, kind: String
        let ageDays: Int
        let expectation, note: String
    }

    private var pending: [PendingItem] = []
    /// Relative path to age in days, applied at the end.
    private var ages: [String: Int] = [:]
    private var cloneNote = "Made with clonefile(2); shares blocks with Movies/original.mov, so removing one frees nothing."

    init(home: URL, now: Date) {
        self.home = home
        self.now = now
    }

    // MARK: Primitives

    func url(_ rel: String) -> URL { home.appendingPathComponent(rel) }

    fileprivate func mkdirs(_ rel: String) throws {
        try fm.createDirectory(at: url(rel), withIntermediateDirectories: true)
    }

    func file(_ rel: String, size: Int) throws {
        precondition(size % 4096 == 0, "\(rel) must be a multiple of 4096 bytes")
        try mkdirs((rel as NSString).deletingLastPathComponent)
        try SplitMix64.bytes(count: size, seedPath: rel).write(to: url(rel))
    }

    /// `count` files of `size` bytes inside `dir`, spread over subfolders by `name`.
    func files(_ dir: String, count: Int, size: Int, name: (Int) -> String = { "file-\(pad($0)).bin" }) throws {
        for i in 0..<count { try file("\(dir)/\(name(i))", size: size) }
    }

    /// node_modules with packages of four files each.
    fileprivate func nodeModules(_ dir: String, files count: Int, size: Int) throws {
        let names = ["index.js", "package.json", "lib/core.js", "lib/util.js"]
        try files(dir, count: count, size: size) { i in "pkg-\(pad(i / 4, 2))/\(names[i % 4])" }
    }

    /// Records `ageDays` for `rel` and everything below it.
    fileprivate func age(_ rel: String, _ days: Int) throws {
        ages[rel] = days
        var st = stat()
        guard lstat(url(rel).path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return }
        for child in try fm.contentsOfDirectory(atPath: url(rel).path) {
            try age("\(rel)/\(child)", days)
        }
    }

    func item(_ key: String, _ path: String, _ kind: String, age days: Int, _ expectation: String, _ note: String) throws {
        if kind != "symlink" { try age(path, days) }
        pending.append(PendingItem(key: key, path: path, kind: kind, ageDays: days, expectation: expectation, note: note))
    }

    // MARK: Contents

    func populate() throws {
        try projects()
        try pnpm()
        try caches()
        try leftovers()
        try downloads()
        try protectedFiles()
        try special()
    }

    private func projects() throws {
        let KB = Self.KB
        // old-web: stale project, 60 days everywhere.
        let oldWeb = "Desktop/projects/old-web"
        try file("\(oldWeb)/package.json", size: 4 * KB)
        try file("\(oldWeb)/src/index.js", size: 8 * KB)
        try nodeModules("\(oldWeb)/node_modules", files: 40, size: 64 * KB)
        try files("\(oldWeb)/.next", count: 10, size: 128 * KB) { "static/chunks/chunk-\(pad($0)).js" }
        try age(oldWeb, 60)
        try item("old-web", "\(oldWeb)/node_modules", "folder", age: 60, "cleanable", "node_modules next to package.json, untouched for 60 days.")
        try item("old-web-next", "\(oldWeb)/.next", "folder", age: 60, "cleanable", "Next.js build output in a stale project.")
        try item("old-web-package-json", "\(oldWeb)/package.json", "file", age: 60, "protected", "Marker file of the project. Never removed.")
        try item("protected-source", "\(oldWeb)/src/index.js", "file", age: 60, "protected", "Project source code. Never removed.")

        // fresh-web: changed 2 days ago.
        let freshWeb = "Desktop/projects/fresh-web"
        try file("\(freshWeb)/package.json", size: 4 * KB)
        try nodeModules("\(freshWeb)/node_modules", files: 20, size: 64 * KB)
        try age(freshWeb, 2)
        try item("fresh-web", "\(freshWeb)/node_modules", "folder", age: 2, "notStale", "node_modules in a project changed 2 days ago.")
        try item("fresh-web-package-json", "\(freshWeb)/package.json", "file", age: 2, "protected", "Marker file of the project. Never removed.")

        // rusty: Rust project with target/.
        let rusty = "Desktop/projects/rusty"
        try file("\(rusty)/Cargo.toml", size: 4 * KB)
        try files("\(rusty)/target", count: 20, size: 256 * KB) { "debug/deps/lib-\(pad($0)).rlib" }
        try age(rusty, 45)
        try item("rusty", "\(rusty)/target", "folder", age: 45, "cleanable", "Rust target next to Cargo.toml, untouched for 45 days.")
        try item("rusty-cargo-toml", "\(rusty)/Cargo.toml", "file", age: 45, "protected", "Marker file of the project. Never removed.")

        // orphan-target: target/ without Cargo.toml.
        let orphan = "Desktop/projects/orphan-target"
        try files("\(orphan)/target", count: 5, size: 64 * KB)
        try age(orphan, 45)
        try item("orphan-target", "\(orphan)/target", "folder", age: 45, "markerMissing", "A folder named target with no Cargo.toml next to it.")

        // notes-modules: node_modules without package.json.
        try nodeModules("Desktop/notes/node_modules", files: 5, size: 16 * KB)
        try age("Desktop/notes", 45)
        try item("notes-modules", "Desktop/notes/node_modules", "folder", age: 45, "markerMissing", "A folder named node_modules with no package.json next to it.")

        // py-venv
        let py = "Desktop/projects/py-tool"
        try file("\(py)/pyproject.toml", size: 4 * KB)
        try files("\(py)/.venv", count: 10, size: 128 * KB) { "lib/python3.12/site-packages/mod-\(pad($0)).so" }
        try age(py, 40)
        try item("py-venv", "\(py)/.venv", "folder", age: 40, "cleanable", "Python virtualenv in a stale project. Review level.")
        try item("py-tool-pyproject", "\(py)/pyproject.toml", "file", age: 40, "protected", "Marker file of the project. Never removed.")
    }

    private func pnpm() throws {
        let store = "Library/pnpm/store/v10/files"
        let app = "Desktop/projects/pnpm-app"
        try files(store, count: 30, size: 128 * Self.KB) { Self.pnpmStoreFile($0) }
        try file("\(app)/package.json", size: 4 * Self.KB)
        for i in 0..<30 {
            let link = "\(app)/node_modules/\(Self.pnpmLinkFile(i))"
            try mkdirs((link as NSString).deletingLastPathComponent)
            guard Darwin.link(url("\(store)/\(Self.pnpmStoreFile(i))").path, url(link).path) == 0 else {
                throw FixtureError.io("link(2) failed for \(link): errno \(errno)")
            }
        }
        try age("Library/pnpm", 30)
        try age(app, 30)
        try item("pnpm-store", store, "folder", age: 30, "cleanable", "pnpm content store. All 30 files are hard-linked from pnpm-app.")
        try item("pnpm-app", "\(app)/node_modules", "folder", age: 30, "cleanable", "node_modules/.pnpm with 30 hard links into pnpm-store. Removing it alone frees nothing.")
        try item("pnpm-app-package-json", "\(app)/package.json", "file", age: 30, "protected", "Marker file of the project. Never removed.")
    }

    static func pnpmStoreFile(_ i: Int) -> String { "\(pad(i, 2))/blob-\(pad(i, 2))" }
    static func pnpmLinkFile(_ i: Int) -> String { ".pnpm/pkg-\(pad(i, 2))@1.0.0/node_modules/pkg-\(pad(i, 2))/index.js" }

    private func caches() throws {
        let KB = Self.KB, MB = Self.MB
        let list: [(String, String, Int, Int, String)] = [
            ("npm-cache", ".npm/_cacache", 20, 256 * KB, "npm download cache."),
            ("xcode-deriveddata", "Library/Developer/Xcode/DerivedData/Ununu-fixture/Build", 15, 512 * KB, "Xcode build data."),
            ("homebrew-cache", "Library/Caches/Homebrew", 4, 1 * MB, "Homebrew download cache."),
            ("chrome-cache", "Library/Caches/Google/Chrome/Default/Cache", 25, 64 * KB, "Chrome browser cache."),
            ("swiftpm-cache", "Library/Caches/org.swift.swiftpm", 5, 256 * KB, "Swift Package Manager cache."),
            ("gradle-cache", ".gradle/caches", 5, 256 * KB, "Gradle caches."),
            ("user-logs", "Library/Logs", 10, 16 * KB, "User log files."),
        ]
        for (key, path, count, size, note) in list {
            try files(path, count: count, size: size)
            try item(key, path, "folder", age: 10, "cleanable", note)
        }
    }

    private func leftovers() throws {
        let KB = Self.KB
        try infoPlist("Applications/Figma.app/Contents/Info.plist", bundleId: "com.figma.Desktop", name: "Figma")
        try item("installed-figma", "Applications/Figma.app", "folder", age: 10, "installedApp", "Installed app. Contents/Info.plist has CFBundleIdentifier com.figma.Desktop.")

        try files("Library/Application Support/Figma", count: 5, size: 64 * KB)
        try item("figma-support", "Library/Application Support/Figma", "folder", age: 10, "installedApp", "Support files of an installed app. Not a leftover.")

        try files("Library/Application Support/Maxon", count: 10, size: 256 * KB)
        try item("maxon-leftover", "Library/Application Support/Maxon", "folder", age: 200, "leftover", "Maxon support files, no Maxon app installed.")

        try files("Library/Application Support/Redshift", count: 8, size: 256 * KB)
        try item("redshift-leftover", "Library/Application Support/Redshift", "folder", age: 200, "leftover", "Redshift support files, no Redshift app installed.")

        try file("Library/Preferences/com.maxon.cinema4d.plist", size: 4 * KB)
        try item("maxon-prefs", "Library/Preferences/com.maxon.cinema4d.plist", "file", age: 200, "leftover", "Preferences of Cinema 4D, which is not installed.")

        try files("Library/Caches/com.redshift3d.redshift", count: 4, size: 128 * KB)
        try item("redshift-cache", "Library/Caches/com.redshift3d.redshift", "folder", age: 200, "leftover", "Redshift cache, no Redshift app installed.")

        try files("Library/Application Support/Autodesk/webdeploy/production", count: 5, size: 256 * KB)
        try item("fusion-allowlisted", "Library/Application Support/Autodesk/webdeploy/production", "folder", age: 20, "allowlisted", "Fusion installs itself here. Never a leftover.")
    }

    private func infoPlist(_ rel: String, bundleId: String, name: String) throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \t<key>CFBundleIdentifier</key>
        \t<string>\(bundleId)</string>
        \t<key>CFBundleName</key>
        \t<string>\(name)</string>
        \t<key>CFBundlePackageType</key>
        \t<string>APPL</string>
        </dict>

        """
        let end = "</plist>\n"
        // Pad with whitespace between </dict> and </plist> to exactly 4096 bytes.
        let padding = 4096 - xml.utf8.count - end.utf8.count
        precondition(padding >= 0)
        let text = xml + String(repeating: "\n", count: padding) + end
        try mkdirs((rel as NSString).deletingLastPathComponent)
        try Data(text.utf8).write(to: url(rel))
    }

    private func downloads() throws {
        let MB = Self.MB
        try file("Downloads/Old-Installer.dmg", size: 2 * MB)
        try item("old-dmg", "Downloads/Old-Installer.dmg", "file", age: 45, "cleanable", "Disk image older than 30 days.")
        try file("Downloads/Setup.pkg", size: 1 * MB)
        try item("old-pkg", "Downloads/Setup.pkg", "file", age: 60, "cleanable", "Installer package older than 30 days.")
        try file("Downloads/New-Installer.dmg", size: 1 * MB)
        try item("new-dmg", "Downloads/New-Installer.dmg", "file", age: 2, "notStale", "Disk image downloaded 2 days ago.")
        try file("Downloads/screen-recording.mov", size: 4 * MB)
        try item("old-video", "Downloads/screen-recording.mov", "file", age: 100, "cleanable", "Large file in Downloads older than 90 days.")
    }

    private func protectedFiles() throws {
        try file("Documents/Report.pages", size: 256 * Self.KB)
        try item("protected-doc", "Documents/Report.pages", "file", age: 30, "protected", "Personal document. Never selected.")
        try file("Pictures/photo.jpg", size: 512 * Self.KB)
        try item("protected-photo", "Pictures/photo.jpg", "file", age: 30, "protected", "Personal photo. Never selected.")
    }

    private func special() throws {
        // Sparse file: 1 GB logical, 4 KB written.
        let sparse = FixtureHome.sparsePath
        try mkdirs((sparse as NSString).deletingLastPathComponent)
        let fd = open(url(sparse).path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        guard fd >= 0 else { throw FixtureError.io("open failed for \(sparse): errno \(errno)") }
        let head = SplitMix64.bytes(count: 4096, seedPath: sparse)
        let written = head.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, 4096) }
        let truncated = ftruncate(fd, 1 << 30)
        close(fd)
        guard written == 4096, truncated == 0 else { throw FixtureError.io("writing \(sparse) failed: errno \(errno)") }
        try item("sparse-file", sparse, "file", age: 10, "special", "Sparse file: logical size 1 GB, allocated about 4 KB. Excluded from totals.")

        // APFS clone.
        try file("Movies/original.mov", size: 2 * Self.MB)
        let src = url("Movies/original.mov").path, dst = url("Movies/clone.mov").path
        if clonefile(src, dst, 0) != 0 {
            let err = errno
            try fm.copyItem(atPath: src, toPath: dst)
            cloneNote = "clonefile(2) failed (errno \(err), probably not APFS); this is a regular copy."
        }
        try item("apfs-clone-original", "Movies/original.mov", "file", age: 10, "special", "Source of the APFS clone at Movies/clone.mov.")
        try item("apfs-clone", "Movies/clone.mov", "file", age: 10, "special", cloneNote)

        // Symlink to ../Documents.
        try fm.createSymbolicLink(atPath: url("Desktop/link-to-documents").path, withDestinationPath: "../Documents")
        try item("symlink-loop", "Desktop/link-to-documents", "symlink", age: 0, "special", "Symlink to ../Documents. Must not be followed.")

        // Locked folder, set to 000 in finish().
        try file("\(FixtureHome.lockedPath)/secret.bin", size: 4 * Self.KB)
        try item("locked-folder", FixtureHome.lockedPath, "folder", age: 10, "special", "Folder with permissions 000. Unreadable during a scan.")
    }

    // MARK: Finish

    func finish(root: URL) throws -> FixtureManifest {
        // Sizes and totals are measured before the folder is locked.
        let items = try pending.map { p in
            FixtureItem(key: p.key, path: p.path, kind: p.kind, logicalBytes: try logicalBytes(p.path),
                        ageDays: p.ageDays, expectation: p.expectation, note: p.note)
        }
        let totals = try measureTotals()

        try applyAges()
        guard chmod(url(FixtureHome.lockedPath).path, 0) == 0 else {
            throw FixtureError.io("chmod failed on \(FixtureHome.lockedPath): errno \(errno)")
        }

        return FixtureManifest(root: root.path, home: home.path, createdAt: now, items: items, totals: totals)
    }

    private func logicalBytes(_ rel: String) throws -> Int64 {
        var st = stat()
        guard lstat(url(rel).path, &st) == 0 else { throw FixtureError.io("missing \(rel)") }
        switch st.st_mode & S_IFMT {
        case S_IFREG: return Int64(st.st_size)
        case S_IFDIR:
            return try fm.contentsOfDirectory(atPath: url(rel).path).reduce(0) { $0 + (try logicalBytes("\(rel)/\($1)")) }
        default: return 0
        }
    }

    private func measureTotals() throws -> FixtureTotals {
        var logical: Int64 = 0, unique: Int64 = 0
        var seen = Set<String>(), linked = Set<String>()
        func walk(_ rel: String) throws {
            let path = rel.isEmpty ? home.path : url(rel).path
            var st = stat()
            guard lstat(path, &st) == 0 else { throw FixtureError.io("missing \(rel)") }
            switch st.st_mode & S_IFMT {
            case S_IFDIR:
                for child in try fm.contentsOfDirectory(atPath: path) {
                    try walk(rel.isEmpty ? child : "\(rel)/\(child)")
                }
            case S_IFREG where rel != FixtureHome.sparsePath:
                let inode = "\(st.st_dev):\(st.st_ino)"
                logical += Int64(st.st_size)
                if seen.insert(inode).inserted { unique += Int64(st.st_size) }
                if st.st_nlink > 1 { linked.insert(inode) }
            default: break
            }
        }
        try walk("")
        return FixtureTotals(logicalBytes: logical, uniqueBytes: unique, hardLinkGroups: linked.count)
    }

    /// Files first, then folders deepest first, so setting a date never changes another one.
    private func applyAges() throws {
        var filesFirst: [(String, Int)] = [], folders: [(String, Int)] = []
        for (rel, days) in ages {
            var st = stat()
            guard lstat(url(rel).path, &st) == 0 else { continue }
            switch st.st_mode & S_IFMT {
            case S_IFDIR: folders.append((rel, days))
            case S_IFLNK: continue
            default: filesFirst.append((rel, days))
            }
        }
        folders.sort { $0.0.split(separator: "/").count > $1.0.split(separator: "/").count }
        for (rel, days) in filesFirst + folders {
            let t = now.timeIntervalSince1970 - Double(days) * 86_400
            let tv = timeval(tv_sec: Int(t), tv_usec: Int32((t - t.rounded(.down)) * 1_000_000))
            var times = [tv, tv]
            guard lutimes(url(rel).path, &times) == 0 else {
                throw FixtureError.io("setting date on \(rel) failed: errno \(errno)")
            }
        }
    }
}

private func pad(_ n: Int, _ width: Int = 3) -> String {
    let s = String(n)
    return String(repeating: "0", count: max(0, width - s.count)) + s
}
