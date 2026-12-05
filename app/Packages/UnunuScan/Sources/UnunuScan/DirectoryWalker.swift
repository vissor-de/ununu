// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import os

/// Measures a directory tree with getattrlistbulk(2): allocated sizes, counts, newest dates.
///
/// - Never follows symlinks. Only regular files add bytes.
/// - Each inode is counted once in the whole scan. A hard-linked file is counted at its canonical
///   occurrence (smallest depth, then smallest path); every other occurrence adds to `sharedElsewhereBytes`.
/// - With `stayOnVolume`, directories on another device are not entered and are listed in `skippedMountPoints`.
/// - Unreadable directories do not throw: they and their ancestors get `fullyReadable = false`.
/// - Directories at every depth go through one shared LIFO work queue, read by N worker threads.
///   The tree is built afterwards from flat per-directory records.
public struct DirectoryWalker: Sendable {
    public let options: ScanOptions

    public init(options: ScanOptions = ScanOptions()) {
        self.options = options
    }

    public func scan(_ root: URL, progress: (@Sendable (ScanProgress) -> Void)? = nil) async throws -> ScanResult {
        try await scan(root, progress: progress, hooks: nil)
    }

    /// `hooks` lets tests observe worker threads and slow the walk down.
    func scan(_ root: URL, progress: (@Sendable (ScanProgress) -> Void)?, hooks: WalkHooks?) async throws -> ScanResult {
        try Task.checkCancellation()

        let rootPath = Self.normalize(root)
        var st = stat()
        guard stat(rootPath, &st) == 0 else { throw ScanError.rootNotFound(rootPath) }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { throw ScanError.rootNotADirectory(rootPath) }

        let rootItem = WorkItem(
            index: 0, parent: -1, path: rootPath,
            name: rootPath == "/" ? "/" : (rootPath as NSString).lastPathComponent,
            depth: 0,
            modified: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000,
            ownerUID: st.st_uid, deviceID: st.st_dev)

        let walk = Walk(
            root: rootItem, options: options,
            workerCount: max(1, options.maxConcurrency ?? Self.performanceCoreCount()),
            sink: ProgressSink(progress), hooks: hooks)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                walk.start(continuation)
            }
        } onCancel: {
            walk.cancel()
        }
    }

    static func normalize(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path.isEmpty ? "/" : path
    }

    static func performanceCoreCount() -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &value, &size, nil, 0) == 0, value > 0 {
            return Int(value)
        }
        return ProcessInfo.processInfo.activeProcessorCount
    }
}

// MARK: - Test hooks

/// Counts running worker threads and can slow each directory down. Tests only.
final class WalkHooks: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (running: 0, started: 0))
    let pauseMicroseconds: UInt32

    init(pauseMicroseconds: UInt32 = 0) {
        self.pauseMicroseconds = pauseMicroseconds
    }

    var running: Int { state.withLock { $0.running } }
    var started: Int { state.withLock { $0.started } }

    fileprivate func workerStarted() { state.withLock { $0.running += 1; $0.started += 1 } }
    fileprivate func workerExited() { state.withLock { $0.running -= 1 } }
    fileprivate func beforeDirectory() { if pauseMicroseconds > 0 { usleep(pauseMicroseconds) } }
}

// MARK: - Walk records

/// A directory waiting in the queue.
private struct WorkItem: Sendable {
    let index: Int
    let parent: Int
    let path: String
    let name: String
    let depth: Int
    let modified: Double
    let ownerUID: UInt32
    let deviceID: Int32
}

/// What one directory read produced. Totals are for this directory's own entries only.
private struct DirRecord: Sendable {
    let index: Int
    let parent: Int
    let path: String
    let name: String
    let depth: Int
    var ownBytes: Int64 = 0
    var ownFiles = 0
    var newest: Double
    let ownerUID: UInt32
    var readable = true
    var markers: Set<String> = []
}

/// One name of a file whose link count is above 1.
private struct LinkOccurrence: Sendable {
    let deviceID: Int32
    let fileID: UInt64
    let size: Int64
    let linkCount: UInt32
    let record: Int
    let path: String
    let depth: Int

    /// Canonical order: smallest depth, then smallest path.
    fileprivate func precedes(_ other: LinkOccurrence) -> Bool {
        depth != other.depth ? depth < other.depth : path < other.path
    }
}

private struct LinkKey: Hashable {
    let deviceID: Int32
    let fileID: UInt64
}

/// Everything one worker collected.
private struct WorkerOutput: Sendable {
    var records: [DirRecord] = []
    var unreadable: [String] = []
    var skipped: [String] = []
}

// MARK: - Walk

/// One scan: the shared queue, the worker threads, and the final assembly.
private final class Walk: @unchecked Sendable {
    private struct Queue: Sendable {
        var stack: [WorkItem] = []
        var nextIndex = 1
        var busy = 0
        var finished = false
        var stopped = false
        var liveWorkers = 0
        var continuation: CheckedContinuation<ScanResult, Error>?
    }

    private static let shardCount = 16

    let root: WorkItem
    let options: ScanOptions
    let workerCount: Int
    let sink: ProgressSink
    let hooks: WalkHooks?
    let started = Date()

    private let queue = OSAllocatedUnfairLock(initialState: Queue())
    /// One signal per queued directory, plus `workerCount` when the walk ends or stops.
    private let available = DispatchSemaphore(value: 0)
    private let links = (0..<Walk.shardCount).map { _ in OSAllocatedUnfairLock(initialState: [LinkOccurrence]()) }
    private let outputs = OSAllocatedUnfairLock(initialState: [WorkerOutput]())

    init(root: WorkItem, options: ScanOptions, workerCount: Int, sink: ProgressSink, hooks: WalkHooks?) {
        self.root = root
        self.options = options
        self.workerCount = workerCount
        self.sink = sink
        self.hooks = hooks
    }

    func start(_ continuation: CheckedContinuation<ScanResult, Error>) {
        queue.withLock { q in
            q.continuation = continuation
            q.liveWorkers = workerCount
            q.stack = [root]
        }
        available.signal()
        for i in 0..<workerCount {
            let thread = Thread { [self] in work() }
            thread.name = "ununu-scan-worker-\(i)"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    func cancel() {
        let alreadyEnded = queue.withLock { q -> Bool in
            let ended = q.finished || q.stopped
            q.stopped = true
            return ended
        }
        if !alreadyEnded { for _ in 0..<workerCount { available.signal() } }
    }

    // MARK: Worker

    private enum Take { case item(WorkItem), retry, exit }

    private func work() {
        hooks?.workerStarted()
        let reader = BulkReader()
        var entries: [RawEntry] = []
        var output = WorkerOutput()

        loop: while true {
            available.wait()
            let take = queue.withLock { q -> Take in
                if q.finished || q.stopped { return .exit }
                guard let item = q.stack.popLast() else { return .retry }
                q.busy += 1
                return .item(item)
            }
            let item: WorkItem
            switch take {
            case .exit: break loop
            case .retry: continue loop
            case .item(let next): item = next
            }

            hooks?.beforeDirectory()
            let children = read(item, reader: reader, entries: &entries, output: &output)

            let ended = queue.withLock { q -> Bool in
                for child in children {
                    q.stack.append(WorkItem(
                        index: q.nextIndex, parent: item.index, path: child.path, name: child.name,
                        depth: child.depth, modified: child.modified, ownerUID: child.ownerUID, deviceID: child.deviceID))
                    q.nextIndex += 1
                }
                q.busy -= 1
                if q.busy == 0 && q.stack.isEmpty && !q.stopped {
                    q.finished = true
                    return true
                }
                return false
            }
            for _ in children { available.signal() }
            if ended { for _ in 0..<workerCount { available.signal() } }
        }

        let collected = output
        outputs.withLock { $0.append(collected) }
        let last = queue.withLock { q -> (CheckedContinuation<ScanResult, Error>, Bool)? in
            q.liveWorkers -= 1
            guard q.liveWorkers == 0, let continuation = q.continuation else { return nil }
            q.continuation = nil
            return (continuation, q.stopped)
        }
        hooks?.workerExited()

        if let (continuation, stopped) = last {
            if stopped {
                continuation.resume(throwing: CancellationError())
            } else {
                continuation.resume(returning: assemble())
            }
        }
    }

    /// A subdirectory found while reading; it gets its index when it is queued.
    private struct Child {
        let path: String
        let name: String
        let depth: Int
        let modified: Double
        let ownerUID: UInt32
        let deviceID: Int32
    }

    /// Reads one directory, appends its record, and returns its subdirectories.
    private func read(_ item: WorkItem, reader: BulkReader, entries: inout [RawEntry], output: inout WorkerOutput) -> [Child] {
        var record = DirRecord(index: item.index, parent: item.parent, path: item.path, name: item.name,
                               depth: item.depth, newest: item.modified, ownerUID: item.ownerUID)
        defer { output.records.append(record) }

        let rootDevice = root.deviceID
        if options.stayOnVolume && item.deviceID != rootDevice {
            output.skipped.append(item.path)
            return []
        }
        let fd = open(item.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            record.readable = false
            output.unreadable.append(item.path)
            return []
        }
        defer { close(fd) }

        if options.stayOnVolume {
            var st = stat()
            if fstat(fd, &st) == 0, st.st_dev != rootDevice {
                output.skipped.append(item.path)
                return []
            }
        }

        entries.removeAll(keepingCapacity: true)
        if reader.readAll(fd: fd, into: &entries) != 0 {
            record.readable = false
            output.unreadable.append(item.path)
        }

        let prefix = item.path == "/" ? "/" : item.path + "/"
        let childDepth = item.depth + 1
        let markerNames = options.markerFileNames, markerSuffixes = options.markerSuffixes
        let wantsMarkers = !markerNames.isEmpty || !markerSuffixes.isEmpty
        var children: [Child] = []
        var bytes: Int64 = 0
        var files = 0

        for entry in entries {
            if entry.error != 0 {
                record.readable = false
                output.unreadable.append(prefix + entry.name)
                continue
            }
            record.newest = max(record.newest, entry.modified)
            if wantsMarkers {
                if markerNames.contains(entry.name) { record.markers.insert(entry.name) }
                for suffix in markerSuffixes where entry.name.hasSuffix(suffix) { record.markers.insert(suffix) }
            }
            switch entry.kind {
            case .file:
                record.ownFiles += 1
                files += 1
                if entry.linkCount > 1 {
                    let occurrence = LinkOccurrence(
                        deviceID: entry.deviceID, fileID: entry.fileID, size: entry.allocatedSize,
                        linkCount: entry.linkCount, record: item.index, path: prefix + entry.name, depth: childDepth)
                    links[Int(entry.fileID % UInt64(Self.shardCount))].withLock { $0.append(occurrence) }
                } else {
                    record.ownBytes += entry.allocatedSize
                    bytes += entry.allocatedSize
                }
            case .directory:
                children.append(Child(path: prefix + entry.name, name: entry.name, depth: childDepth,
                                      modified: entry.modified, ownerUID: entry.ownerUID, deviceID: entry.deviceID))
            case .symlink, .other:
                record.ownFiles += 1
                files += 1
            }
        }
        sink.add(files: files, bytes: bytes, path: item.path)
        return children
    }

    // MARK: Assembly

    /// Applies hard-link dedupe, aggregates bottom-up and builds the retained tree.
    private func assemble() -> ScanResult {
        let collected = outputs.withLock { $0 }
        let count = queue.withLock { $0.nextIndex }

        var parent = [Int](repeating: -1, count: count)
        var depth = [Int](repeating: 0, count: count)
        var path = [String](repeating: "", count: count)
        var name = [String](repeating: "", count: count)
        var owner = [UInt32](repeating: 0, count: count)
        var size = [Int64](repeating: 0, count: count)
        var shared = [Int64](repeating: 0, count: count)
        var files = [Int](repeating: 0, count: count)
        var dirs = [Int](repeating: 0, count: count)
        var newest = [Double](repeating: 0, count: count)
        var readable = [Bool](repeating: true, count: count)
        var markers = [Set<String>](repeating: [], count: count)
        var unreadable: [String] = []
        var skipped: [String] = []

        for output in collected {
            for r in output.records {
                parent[r.index] = r.parent
                depth[r.index] = r.depth
                path[r.index] = r.path
                name[r.index] = r.name
                owner[r.index] = r.ownerUID
                size[r.index] = r.ownBytes
                files[r.index] = r.ownFiles
                newest[r.index] = r.newest
                readable[r.index] = r.readable
                markers[r.index] = r.markers
            }
            unreadable += output.unreadable
            skipped += output.skipped
        }

        // Hard links: bytes once at the canonical occurrence, everything else is shared elsewhere.
        var canonical: [LinkKey: LinkOccurrence] = [:]
        var seen: [LinkKey: (count: Int, linkCount: UInt32)] = [:]
        let occurrences = links.flatMap { shard in shard.withLock { $0 } }
        for o in occurrences {
            let key = LinkKey(deviceID: o.deviceID, fileID: o.fileID)
            let previous = seen[key] ?? (0, 0)
            seen[key] = (previous.count + 1, max(previous.linkCount, o.linkCount))
            if let current = canonical[key], !o.precedes(current) { continue }
            canonical[key] = o
        }
        var savings: Int64 = 0
        for o in occurrences {
            let key = LinkKey(deviceID: o.deviceID, fileID: o.fileID)
            if options.countExternalLinksAsShared, let group = seen[key], group.count < Int(group.linkCount) {
                // Also linked from outside this scan: removing what was scanned would not free it.
                shared[o.record] += o.size
                continue
            }
            // Every occurrence put its key in `canonical` in the loop above.
            guard let c = canonical[key] else { continue }
            if c.record == o.record && c.path == o.path {
                size[o.record] += o.size
            } else {
                shared[o.record] += o.size
                savings += o.size
            }
        }

        // A child is always queued after its parent, so its index is larger: walk indices downwards.
        var children = [[Int]](repeating: [], count: count)
        for i in stride(from: count - 1, to: 0, by: -1) {
            let p = parent[i]
            size[p] += size[i]
            shared[p] += shared[i]
            files[p] += files[i]
            dirs[p] += 1 + dirs[i]
            newest[p] = max(newest[p], newest[i])
            readable[p] = readable[p] && readable[i]
            children[p].append(i)
        }

        func collapsed(_ i: Int) -> Bool {
            options.collapsedPaths.contains(path[i]) || options.collapsedNames.contains(name[i])
        }

        func node(_ i: Int, keepChildren: Bool) -> ScanNode {
            var kept: [ScanNode] = []
            if keepChildren {
                kept = children[i].map { c in
                    node(c, keepChildren: depth[c] < options.retainDepth && !collapsed(c))
                }
                kept.sort {
                    $0.allocatedSize != $1.allocatedSize ? $0.allocatedSize > $1.allocatedSize : $0.name < $1.name
                }
            }
            return ScanNode(
                path: path[i], name: name[i], allocatedSize: size[i], sharedElsewhereBytes: shared[i],
                fileCount: files[i], directoryCount: dirs[i],
                newestModification: Date(timeIntervalSince1970: newest[i]),
                ownerUID: owner[i], fullyReadable: readable[i], children: kept, markers: markers[i])
        }

        let rootNode = node(0, keepChildren: options.retainDepth > 0 && !collapsed(0))
        return ScanResult(
            root: rootNode,
            unreadablePaths: unreadable.sorted(),
            skippedMountPoints: skipped.sorted(),
            duration: Date().timeIntervalSince(started),
            hardLinkSavings: savings)
    }
}

// MARK: - Progress

/// Collects progress from all workers and reports it at most every 250 ms.
private final class ProgressSink: Sendable {
    private struct State {
        var files = 0
        var bytes: Int64 = 0
        var lastReport = DispatchTime.now().uptimeNanoseconds
    }

    private let callback: (@Sendable (ScanProgress) -> Void)?
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(_ callback: (@Sendable (ScanProgress) -> Void)?) {
        self.callback = callback
    }

    fileprivate func add(files: Int, bytes: Int64, path: String) {
        guard let callback else { return }
        let snapshot = state.withLock { s -> ScanProgress? in
            s.files += files
            s.bytes += bytes
            let now = DispatchTime.now().uptimeNanoseconds
            guard now &- s.lastReport >= 250_000_000 else { return nil }
            s.lastReport = now
            return ScanProgress(filesScanned: s.files, bytesScanned: s.bytes, currentPath: path)
        }
        if let snapshot { callback(snapshot) }
    }
}
