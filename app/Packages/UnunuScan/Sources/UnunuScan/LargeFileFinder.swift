// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CoreServices
import Darwin
import Foundation
import os
import UniformTypeIdentifiers

/// The date a large file was last used, and where it comes from.
public struct LastUse: Sendable, Equatable, Codable {
    public enum Source: String, Sendable, Codable {
        /// Spotlight's last opened date.
        case opened
        /// When the file was added to its folder (kMDItemDateAdded).
        case added
        /// The file's creation date.
        case created
        /// The file's last content change.
        case changed
    }

    public var source: Source
    public var date: Date

    public init(_ source: Source, _ date: Date) {
        self.source = source
        self.date = date
    }

    /// The open date when there is one. Otherwise the newest of the added, creation and modification dates that
    /// exist, so a file changed recently never looks old; on a tie the earlier source in that order wins.
    public static func pick(opened: Date?, added: Date?, created: Date?, modified: Date?) -> LastUse? {
        if let opened { return LastUse(.opened, opened) }
        var best: LastUse?
        for (source, date) in [(Source.added, added), (.created, created), (.changed, modified)] {
            guard let date else { continue }
            if let current = best, date <= current.date { continue }
            best = LastUse(source, date)
        }
        return best
    }
}

/// A large file in the user's home folder (or a virtual machine bundle, measured as one item).
public struct LargeFile: Sendable, Equatable, Codable {
    public var path: String
    public var name: String
    public var allocatedSize: Int64
    /// Nil only when no date at all could be read.
    public var lastUse: LastUse?
    /// The UTType identifier, when macOS knows one.
    public var contentType: String?
    /// A bundle folder (.pvm, .utm) listed as one item.
    public var isFolder: Bool

    public init(path: String, name: String, allocatedSize: Int64, lastUse: LastUse?, contentType: String?, isFolder: Bool = false) {
        self.path = path
        self.name = name
        self.allocatedSize = allocatedSize
        self.lastUse = lastUse
        self.contentType = contentType
        self.isFolder = isFolder
    }
}

public struct LargeFileSearch: Sendable, Equatable {
    /// Largest first.
    public var files: [LargeFile]
    /// Files looked at.
    public var filesLookedAt: Int
    /// Folders that could not be read.
    public var unreadableCount: Int
    public var duration: TimeInterval
}

/// Finds the user's own large files: regular files of 100 MB or more (allocated) in the home folder. Read-only.
///
/// Walks with getattrlistbulk on worker threads, like DirectoryWalker: stays on the volume, never follows symlinks,
/// one thread per performance core. Skips ~/Library, ~/.Trash, the insides of packages and bundles, cloud-only
/// placeholders (never downloaded, and their folders are never opened, so nothing is downloaded), and everything at
/// or below `excludedPaths` (rule matches, which belong to Cleanable). Hard-linked files are listed once.
public struct LargeFileFinder: Sendable {
    public static let defaultMinimumBytes: Int64 = 100_000_000
    /// Package extensions skipped without asking LaunchServices.
    public static let packageExtensions: Set<String> = [
        "app", "photoslibrary", "musiclibrary", "tvlibrary", "aplibrary", "fcpbundle", "imovielibrary", "bundle",
        "framework", "plugin", "kext", "xcarchive", "logicx", "band", "pages", "numbers", "key", "rtfd", "sparsebundle",
    ]
    /// Virtual machine bundles: listed as one item with the size of everything inside.
    public static let itemFolderExtensions: Set<String> = ["pvm", "utm"]
    /// SF_DATALESS: the file or folder's content is only in the cloud.
    static let datalessFlag: UInt32 = 0x4000_0000

    public var home: String
    public var excludedPaths: Set<String>
    public var minimumBytes: Int64
    public var maxConcurrency: Int?
    /// The dates of one path: Spotlight's last opened and added dates, and the file system's creation and
    /// modification dates. Tests inject their own.
    public var dates: @Sendable (String) -> FileDates
    public var isPackage: @Sendable (String) -> Bool

    public init(home: String = NSHomeDirectory(), excludedPaths: Set<String> = [], minimumBytes: Int64 = defaultMinimumBytes,
                maxConcurrency: Int? = nil,
                dates: @escaping @Sendable (String) -> FileDates = LargeFileFinder.fileDates,
                isPackage: @escaping @Sendable (String) -> Bool = LargeFileFinder.launchServicesIsPackage) {
        // Real paths, so what the finder returns is what the safety check sees (standardizing alone turns
        // /private/var into /var).
        self.home = Self.realPath(DirectoryWalker.normalize(URL(fileURLWithPath: home)))
        self.excludedPaths = Set(excludedPaths.map { Self.realPath(DirectoryWalker.normalize(URL(fileURLWithPath: $0))) })
        self.minimumBytes = minimumBytes
        self.maxConcurrency = maxConcurrency
        self.dates = dates
        self.isPackage = isPackage
    }

    /// `progress` gets the number of files looked at so far, at most every 0.1 s. Throws CancellationError when the
    /// task is cancelled.
    public func find(progress: (@Sendable (Int) -> Void)? = nil) async throws -> LargeFileSearch {
        try Task.checkCancellation()
        let started = Date()
        var st = stat()
        guard lstat(home, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { throw ScanError.rootNotFound(home) }

        let skipped: Set<String> = [home + "/Library", home + "/.Trash"]
        let search = LargeFileWalk(root: home, device: st.st_dev, skipped: skipped.union(excludedPaths),
                                   minimumBytes: minimumBytes, isPackage: isPackage,
                                   workerCount: max(1, maxConcurrency ?? DirectoryWalker.performanceCoreCount()),
                                   progress: progress)
        let found = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in search.start(continuation) }
        } onCancel: {
            search.cancel()
        }

        var files = found.files
        // Virtual machine bundles: one item each, measured whole.
        for folder in found.itemFolders {
            try Task.checkCancellation()
            let result = try await DirectoryWalker(options: ScanOptions(retainDepth: 0, maxConcurrency: maxConcurrency))
                .scan(URL(fileURLWithPath: folder))
            if result.root.allocatedSize >= minimumBytes {
                files.append(LargeFile(path: folder, name: (folder as NSString).lastPathComponent,
                                       allocatedSize: result.root.allocatedSize, lastUse: nil, contentType: nil, isFolder: true))
            }
        }

        for index in files.indices {
            try Task.checkCancellation()
            let read = dates(files[index].path)
            files[index].lastUse = LastUse.pick(opened: read.opened, added: read.added, created: read.created, modified: read.modified)
            files[index].contentType = (try? URL(fileURLWithPath: files[index].path)
                .resourceValues(forKeys: [.contentTypeKey]))?.contentType?.identifier
        }
        files.sort { $0.allocatedSize != $1.allocatedSize ? $0.allocatedSize > $1.allocatedSize : $0.path < $1.path }
        return LargeFileSearch(files: files, filesLookedAt: found.filesLookedAt, unreadableCount: found.unreadable,
                               duration: Date().timeIntervalSince(started))
    }

    public struct FileDates: Sendable, Equatable {
        public var opened: Date?
        public var added: Date?
        public var created: Date?
        public var modified: Date?

        public init(opened: Date? = nil, added: Date? = nil, created: Date? = nil, modified: Date? = nil) {
            self.opened = opened
            self.added = added
            self.created = created
            self.modified = modified
        }
    }

    /// kMDItemLastUsedDate, only for files Spotlight indexed (it computes a guess for the others); kMDItemDateAdded,
    /// else the file system's added date; creation and modification dates from the file system. Read-only.
    public static func fileDates(_ path: String) -> FileDates {
        var dates = FileDates()
        if let item = MDItemCreate(kCFAllocatorDefault, path as CFString) {
            let names = (MDItemCopyAttributeNames(item) as? [String]) ?? []
            if names.contains(kMDItemContentTypeTree as String) {
                dates.opened = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
                dates.added = MDItemCopyAttribute(item, kMDItemDateAdded) as? Date
            }
        }
        let values = try? URL(fileURLWithPath: path)
            .resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey])
        dates.added = dates.added ?? values?.addedToDirectoryDate
        dates.created = values?.creationDate
        dates.modified = values?.contentModificationDate
        return dates
    }

    /// realpath(3), or the path itself when it cannot be resolved.
    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Whether macOS treats the folder as a package.
    public static func launchServicesIsPackage(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
    }
}

/// What the walk found before the per-file details.
struct LargeFileWalkResult: Sendable {
    var files: [LargeFile] = []
    var itemFolders: [String] = []
    var filesLookedAt = 0
    var unreadable = 0
}

/// The worker threads and their shared LIFO queue of folders.
final class LargeFileWalk: @unchecked Sendable {
    private struct State {
        var stack: [String] = []
        var busy = 0
        var finished = false
        var stopped = false
        var liveWorkers = 0
        var continuation: CheckedContinuation<LargeFileWalkResult, Error>?
        var result = LargeFileWalkResult()
        /// (device, file id) of hard-linked files already listed.
        var links: Set<[UInt64]> = []
        var lastProgress = Date.distantPast
    }

    let root: String
    let device: Int32
    let skipped: Set<String>
    let minimumBytes: Int64
    let isPackage: @Sendable (String) -> Bool
    let workerCount: Int
    let progress: (@Sendable (Int) -> Void)?
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let available = DispatchSemaphore(value: 0)

    init(root: String, device: Int32, skipped: Set<String>, minimumBytes: Int64, isPackage: @escaping @Sendable (String) -> Bool,
         workerCount: Int, progress: (@Sendable (Int) -> Void)?) {
        self.root = root
        self.device = device
        self.skipped = skipped
        self.minimumBytes = minimumBytes
        self.isPackage = isPackage
        self.workerCount = workerCount
        self.progress = progress
    }

    func start(_ continuation: CheckedContinuation<LargeFileWalkResult, Error>) {
        state.withLock { s in
            s.continuation = continuation
            s.liveWorkers = workerCount
            s.stack = [root]
        }
        available.signal()
        for i in 0..<workerCount {
            let thread = Thread { [self] in work() }
            thread.name = "ununu-large-files-\(i)"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    func cancel() {
        let ended = state.withLock { s -> Bool in
            let ended = s.finished || s.stopped
            s.stopped = true
            return ended
        }
        if !ended { for _ in 0..<workerCount { available.signal() } }
    }

    private enum Take { case folder(String), retry, exit }

    private func work() {
        let reader = BulkReader(flags: true)
        var entries: [RawEntry] = []
        loop: while true {
            available.wait()
            let take = state.withLock { s -> Take in
                if s.finished || s.stopped { return .exit }
                guard let folder = s.stack.popLast() else { return .retry }
                s.busy += 1
                return .folder(folder)
            }
            let folder: String
            switch take {
            case .exit: break loop
            case .retry: continue loop
            case .folder(let next): folder = next
            }

            let found = read(folder, reader: reader, entries: &entries)
            let (ended, report) = state.withLock { s -> (Bool, Int?) in
                s.stack.append(contentsOf: found.folders)
                s.result.itemFolders += found.itemFolders
                s.result.filesLookedAt += found.looked
                s.result.unreadable += found.unreadable
                for file in found.files {
                    if let key = file.link {
                        guard s.links.insert(key).inserted else { continue }
                    }
                    s.result.files.append(file.file)
                }
                var report: Int?
                let now = Date()
                if now.timeIntervalSince(s.lastProgress) >= 0.1 {
                    s.lastProgress = now
                    report = s.result.filesLookedAt
                }
                s.busy -= 1
                if s.busy == 0 && s.stack.isEmpty && !s.stopped {
                    s.finished = true
                    return (true, report)
                }
                return (false, report)
            }
            if let report { progress?(report) }
            for _ in found.folders { available.signal() }
            if ended { for _ in 0..<workerCount { available.signal() } }
        }

        let last = state.withLock { s -> (CheckedContinuation<LargeFileWalkResult, Error>, Bool, LargeFileWalkResult)? in
            s.liveWorkers -= 1
            guard s.liveWorkers == 0, let continuation = s.continuation else { return nil }
            s.continuation = nil
            return (continuation, s.stopped, s.result)
        }
        if let (continuation, stopped, result) = last {
            if stopped {
                continuation.resume(throwing: CancellationError())
            } else {
                progress?(result.filesLookedAt)
                continuation.resume(returning: result)
            }
        }
    }

    private struct Found {
        var folders: [String] = []
        var itemFolders: [String] = []
        var files: [(file: LargeFile, link: [UInt64]?)] = []
        var looked = 0
        var unreadable = 0
    }

    enum Decision: Equatable { case skip, looked, file, folder, itemFolder }

    /// What to do with one directory entry.
    func decide(_ entry: RawEntry, path: String) -> Decision {
        if skipped.contains(path) { return .skip }
        let dataless = entry.flags & LargeFileFinder.datalessFlag != 0
        switch entry.kind {
        case .file:
            // Cloud-only placeholders are never listed (their content is not on this Mac).
            return dataless || entry.allocatedSize < minimumBytes ? .looked : .file
        case .directory:
            // Folders whose content is only in the cloud are never opened, so nothing is downloaded.
            guard !dataless, entry.deviceID == device else { return .skip }
            let ext = (entry.name as NSString).pathExtension.lowercased()
            if LargeFileFinder.itemFolderExtensions.contains(ext) { return .itemFolder }
            if !ext.isEmpty && (LargeFileFinder.packageExtensions.contains(ext) || isPackage(path)) { return .skip }
            return .folder
        case .symlink, .other:
            // Never followed.
            return .looked
        }
    }

    private func read(_ folder: String, reader: BulkReader, entries: inout [RawEntry]) -> Found {
        var found = Found()
        let fd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            found.unreadable = 1
            return found
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_dev == device else { return found }

        entries.removeAll(keepingCapacity: true)
        if reader.readAll(fd: fd, into: &entries) != 0 { found.unreadable = 1 }
        let prefix = folder == "/" ? "/" : folder + "/"
        for entry in entries where entry.error == 0 {
            let path = prefix + entry.name
            switch decide(entry, path: path) {
            case .skip:
                continue
            case .looked:
                found.looked += 1
            case .file:
                found.looked += 1
                let file = LargeFile(path: path, name: entry.name, allocatedSize: entry.allocatedSize, lastUse: nil,
                                     contentType: nil)
                found.files.append((file, entry.linkCount > 1 ? [UInt64(UInt32(bitPattern: entry.deviceID)), entry.fileID] : nil))
            case .folder:
                found.folders.append(path)
            case .itemFolder:
                found.itemFolders.append(path)
            }
        }
        return found
    }
}
