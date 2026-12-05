// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuScan

// Read-only: measures a folder and prints what it found. Never writes, moves or deletes anything.
//
//   swift run -c release ununu-scan <path> [--depth N]
//   swift run -c release ununu-scan --info <path>     volume capacity and local snapshots
//   swift run -c release ununu-scan --overview        whole disk grouped into areas
//   swift run -c release ununu-scan --cache-test      scan cache timing, in a temp folder only
//   swift run -c release ununu-scan --fda             Full Disk Access probes of the process running this tool

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let usage = "usage: ununu-scan <path> [--depth N]\n       ununu-scan --info <path>\n       ununu-scan --overview\n       ununu-scan --cache-test\n       ununu-scan --fda"
var arguments = Array(CommandLine.arguments.dropFirst())
var options = ScanOptions()

var overviewMode = false
if arguments == ["--overview"] {
    overviewMode = true
    arguments = []
}

if arguments == ["--fda"] {
    for result in FullDiskAccess.probe() {
        print("\(result.outcome.rawValue.padding(toLength: 20, withPad: " ", startingAt: 0))  \(result.path)")
    }
    print("Status: \(FullDiskAccess.status().rawValue)")
    print("This shows the access of the app running this tool (Terminal), not of Ununu.app.")
    exit(0)
}

var cacheTestMode = false
if arguments == ["--cache-test"] {
    cacheTestMode = true
    arguments = []
}

var infoMode = false
if let flag = arguments.firstIndex(of: "--info") {
    infoMode = true
    arguments.remove(at: flag)
}

if let flag = arguments.firstIndex(of: "--depth") {
    guard flag + 1 < arguments.count, let depth = Int(arguments[flag + 1]), depth >= 1 else { fail(usage) }
    options.retainDepth = depth
    arguments.removeSubrange(flag...(flag + 1))
}
guard overviewMode || cacheTestMode || (arguments.count == 1 && !arguments[0].hasPrefix("-")) else { fail(usage) }
if infoMode && options != ScanOptions() { fail(usage) }

enum Format {
    static func grouped(_ n: Int64) -> String {
        var out = ""
        for (i, c) in String(n).reversed().enumerated() {
            if i > 0 && i % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return String(out.reversed())
    }

    static func grouped(_ n: Int) -> String { grouped(Int64(n)) }

    /// Like Finder: 1 GB = 1,000,000,000 bytes, one decimal.
    static func gb(_ bytes: Int64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }

    static func left(_ s: String, _ width: Int) -> String {
        String(repeating: " ", count: max(0, width - s.count)) + s
    }
}

/// Prints volume capacity and local snapshots for `path`, then exits.
func printInfo(_ path: String) async {
    let line = { (label: String, bytes: Int64) in
        print("\(label.padding(toLength: 34, withPad: " ", startingAt: 0))\(Format.left(Format.grouped(bytes), 19)) bytes  (\(Format.gb(bytes)))")
    }
    do {
        let c = try Volumes.capacity(for: URL(fileURLWithPath: path))
        print("Path:                             \(c.path)")
        print("Mount point:                      \(c.mountPoint)")
        print("Volume name:                      \(c.volumeName)")
        print("File system:                      \(c.fileSystem)")
        line("Total:", c.totalBytes)
        line("Available (free now):", c.availableBytes)
        line("Available for important usage:", c.availableForImportantUsageBytes)
        line("Available for opportunistic usage:", c.availableForOpportunisticUsageBytes)
        line("Purgeable:", c.purgeableBytes)
        line("Used:", c.usedBytes)
        print("Read at:                          \(ISO8601DateFormatter().string(from: c.readAt))")
    } catch {
        fail("error: \(error)")
    }

    print("")
    do {
        let snapshots = try await Snapshots.listLocal(volume: "/")
        print("Local snapshots (/):              \(snapshots.count)")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss zzz"
        for s in snapshots {
            let date = s.date.map { formatter.string(from: $0) } ?? "no date"
            print("  \(s.name)  [\(s.kind.rawValue)]  \(date)")
        }
        print("Snapshot sizes cannot be measured reliably from user space.")
    } catch {
        print("Local snapshots (/):              unavailable (\(error))")
    }
}

if infoMode {
    await printInfo(arguments[0])
    exit(0)
}

/// Scans the whole disk and prints every area with its largest items.
func printOverview() async {
    let tty = isatty(STDERR_FILENO) != 0
    do {
        let overview = try await DiskScanner.scanWholeDisk { p in
            guard tty else { return }
            let line = "\u{1B}[2K\rScanning… \(Format.grouped(p.filesScanned)) files, \(Format.gb(p.bytesScanned))"
            FileHandle.standardError.write(Data(line.utf8))
        }.overview
        if tty { FileHandle.standardError.write(Data("\u{1B}[2K\r".utf8)) }

        let c = overview.capacity
        print("Disk: \(c.volumeName) (\(c.mountPoint)), total \(Format.gb(c.totalBytes)), used \(Format.gb(c.usedBytes)), available \(Format.gb(c.availableForImportantUsageBytes))")
        print("")
        for usage in overview.areas {
            let size = usage.bytes.map { Format.left(Format.gb($0), 9) } ?? "  unknown"
            let extra = usage.area == .snapshots ? "  (\(overview.snapshotCount) local snapshots, size not measurable)" : ""
            print("\(size)  \(usage.area.displayName)\(extra)")
            for item in usage.largest {
                print("             \(Format.left(Format.gb(item.bytes), 9))  \(item.path)")
            }
        }
        print("")
        print("Scanned:      \(Format.grouped(overview.scannedBytes)) bytes (\(Format.gb(overview.scannedBytes)))")
        print("Unmeasured:   \(Format.grouped(overview.unmeasuredBytes)) bytes (\(Format.gb(overview.unmeasuredBytes)))  in System and macOS managed")
        print("Overcount:    \(Format.grouped(overview.overcountBytes)) bytes (\(Format.gb(overview.overcountBytes)))")
        print("Partial:      \(overview.partial ? "yes" : "no"), \(Format.grouped(overview.unreadableCount)) unreadable paths")
        print("Full Disk Access: \(overview.fullDiskAccess.rawValue)")
        print("Snapshots:    \(overview.snapshotCount)")
        print("Duration:     \(String(format: "%.2f", overview.duration)) s")
    } catch {
        fail("error: \(error)")
    }
}

if overviewMode {
    await printOverview()
    exit(0)
}

/// Runs scanWithCache twice against a temp cache folder (never the real Application Support), then deletes it.
func runCacheTest() async {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("ununu-cache-test-\(UUID().uuidString)")
    let cache = ScanCache(directory: folder)
    defer {
        try? fm.removeItem(at: folder)
        print("Removed \(folder.path)")
    }
    print("Cache folder: \(folder.path)")

    for run in 1...2 {
        let start = Date()
        var cachedAfter: TimeInterval?
        var finished: CachedScan?
        var finishedAfter: TimeInterval = 0
        for await update in DiskScanner.scanWithCache(cache: cache) {
            switch update {
            case .cached:
                cachedAfter = Date().timeIntervalSince(start)
            case .progress:
                break
            case .finished(let scan):
                finished = scan
                finishedAfter = Date().timeIntervalSince(start)
            case .failed(let message):
                print("Run \(run): failed: \(message)")
            }
        }
        let cachedText = cachedAfter.map { String(format: "cached result after %.1f ms", $0 * 1000) } ?? "no cached result"
        print("Run \(run): \(cachedText)")
        if let finished {
            func count(_ n: ScanNode) -> Int { 1 + n.children.reduce(0) { $0 + count($1) } }
            print(String(format: "Run %d: finished after %.2f s (scan duration %.2f s), cached tree has %d nodes",
                         run, finishedAfter, finished.overview.duration, count(finished.tree)))
        }
        let size = (try? fm.attributesOfItem(atPath: cache.fileURL.path)[.size] as? Int) ?? nil
        print("Run \(run): cache file \(size.map { Format.grouped($0) + " bytes" } ?? "missing")")
    }
}

if cacheTestMode {
    await runCacheTest()
    exit(0)
}

let showProgress = isatty(STDERR_FILENO) != 0
let walker = DirectoryWalker(options: options)
let root = URL(fileURLWithPath: arguments[0])

do {
    let result = try await walker.scan(root) { p in
        guard showProgress else { return }
        let line = "\u{1B}[2K\rScanning… \(Format.grouped(p.filesScanned)) files, \(Format.gb(p.bytesScanned))"
        FileHandle.standardError.write(Data(line.utf8))
    }
    if showProgress { FileHandle.standardError.write(Data("\u{1B}[2K\r".utf8)) }

    let node = result.root
    print("Path:            \(node.path)")
    print("Total:           \(Format.grouped(node.allocatedSize)) bytes (\(Format.gb(node.allocatedSize)))")
    print("Files:           \(Format.grouped(node.fileCount))")
    print("Directories:     \(Format.grouped(node.directoryCount))")
    print("Duration:        \(String(format: "%.2f", result.duration)) s")
    print("Unreadable:      \(Format.grouped(result.unreadablePaths.count)) paths\(node.fullyReadable ? "" : " (partial scan)")")
    print("Hard-link savings: \(Format.grouped(result.hardLinkSavings)) bytes (\(Format.gb(result.hardLinkSavings)))")
    print("Skipped mounts:  \(result.skippedMountPoints.count)")
    for path in result.skippedMountPoints { print("                 \(path)") }
    print("Largest children:")
    for child in node.children.prefix(10) {
        let size = Format.left(Format.gb(child.allocatedSize), 9)
        let bytes = Format.left(Format.grouped(child.allocatedSize), 17)
        let shared = child.sharedElsewhereBytes > 0
            ? "  (\(Format.grouped(child.sharedElsewhereBytes)) bytes hard-linked, counted elsewhere)" : ""
        print("  \(size)  \(bytes) bytes  \(child.name)\(shared)")
    }
} catch {
    fail("error: \(error)")
}
