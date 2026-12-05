// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// The last whole-disk scan, kept on disk so the app opens instantly. Paths and sizes only; never sent anywhere.
public struct CachedScan: Codable, Sendable, Equatable {
    /// 2: DiskOverview gained fullDiskAccess.
    public static let currentSchemaVersion = 2
    /// Tree pruning used when a scan is cached.
    public static let treeMaxDepth = 5
    public static let treeMinBytes: Int64 = 10_000_000

    public var schemaVersion: Int
    public var overview: DiskOverview
    /// Pruned to `treeMaxDepth` levels below the data root and children of at least `treeMinBytes`.
    public var tree: ScanNode

    public init(schemaVersion: Int, overview: DiskOverview, tree: ScanNode) {
        self.schemaVersion = schemaVersion
        self.overview = overview
        self.tree = tree
    }

    /// The cacheable form of a whole-disk scan: current schema, pruned tree.
    public init(_ scan: WholeDiskScan) {
        self.init(schemaVersion: Self.currentSchemaVersion, overview: scan.overview,
                  tree: scan.tree.pruned(maxDepth: Self.treeMaxDepth, minBytes: Self.treeMinBytes))
    }
}

/// Reads and writes `last-scan.plist` (binary property list) in one folder.
public struct ScanCache: Sendable {
    public static let fileName = "last-scan.plist"

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// ~/Library/Application Support/Ununu, created on first save.
    public static var standard: ScanCache {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return ScanCache(directory: support.appendingPathComponent("Ununu", isDirectory: true))
    }

    public var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    /// Nil when the file is missing, unreadable, corrupt or from another schema version. Never throws, never deletes.
    public func load() -> CachedScan? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = PropertyListDecoder()
        // Check the version first, so a newer or older layout is never decoded as this one.
        guard let header = try? decoder.decode(SchemaHeader.self, from: data),
              header.schemaVersion == CachedScan.currentSchemaVersion
        else { return nil }
        return try? decoder.decode(CachedScan.self, from: data)
    }

    /// Writes atomically: a temp file in the same folder, mode 0600, then renamed over the old file.
    public func save(_ scan: CachedScan) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])

        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(scan)

        let temp = directory.appendingPathComponent(".\(Self.fileName).\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temp.path])
        }
        // createFile is subject to the umask; make sure the mode is exactly 0600.
        chmod(temp.path, 0o600)
        guard rename(temp.path, fileURL.path) == 0 else {
            let code = errno
            try? fm.removeItem(at: temp)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    /// Removes the cache file if present.
    public func clear() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    private struct SchemaHeader: Decodable {
        let schemaVersion: Int
    }
}

/// What `DiskScanner.scanWithCache` reports, in order.
public enum ScanUpdate: Sendable {
    /// The previous scan from the cache, if there is one. Always first.
    case cached(CachedScan)
    case progress(ScanProgress)
    /// The fresh scan, already saved to the cache. Always last on success.
    case finished(CachedScan)
    case failed(String)
}

extension DiskScanner {
    /// Yields the cached scan at once, then scans the whole disk, saves the result and yields it.
    /// Stopping iteration cancels the scan.
    public static func scanWithCache(cache: ScanCache = .standard) -> AsyncStream<ScanUpdate> {
        scanWithCache(cache: cache) { progress in try await scanWholeDisk(progress: progress) }
    }

    /// Same as above with the scan injected, for tests.
    static func scanWithCache(
        cache: ScanCache,
        scan: @escaping @Sendable (@escaping @Sendable (ScanProgress) -> Void) async throws -> WholeDiskScan
    ) -> AsyncStream<ScanUpdate> {
        AsyncStream { continuation in
            let task = Task {
                if let cached = cache.load() {
                    continuation.yield(.cached(cached))
                }
                do {
                    let result = try await scan { continuation.yield(.progress($0)) }
                    let fresh = CachedScan(result)
                    do {
                        try cache.save(fresh)
                    } catch {
                        continuation.yield(.failed("The scan finished, but saving it to the cache failed: \(error)"))
                    }
                    continuation.yield(.finished(fresh))
                } catch {
                    continuation.yield(.failed(String(describing: error)))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
