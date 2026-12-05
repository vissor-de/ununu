// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation

/// Capacity of the volume that holds a path, read fresh from the system.
public struct VolumeCapacity: Sendable, Equatable, Codable {
    /// The path that was asked about.
    public var path: String
    /// From statfs f_mntonname.
    public var mountPoint: String
    public var volumeName: String
    /// From statfs f_fstypename, for example "apfs".
    public var fileSystem: String
    public var totalBytes: Int64
    /// Really free right now (volumeAvailableCapacityKey).
    public var availableBytes: Int64
    /// What macOS Settings shows as available. Includes purgeable space.
    public var availableForImportantUsageBytes: Int64
    public var availableForOpportunisticUsageBytes: Int64
    /// Space macOS can free on its own when needed: max(0, important − available).
    public var purgeableBytes: Int64
    /// total − availableForImportantUsage.
    public var usedBytes: Int64
    public var readAt: Date

    public init(path: String, mountPoint: String, volumeName: String, fileSystem: String, totalBytes: Int64,
                availableBytes: Int64, availableForImportantUsageBytes: Int64,
                availableForOpportunisticUsageBytes: Int64, readAt: Date) {
        self.path = path
        self.mountPoint = mountPoint
        self.volumeName = volumeName
        self.fileSystem = fileSystem
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.availableForImportantUsageBytes = availableForImportantUsageBytes
        self.availableForOpportunisticUsageBytes = availableForOpportunisticUsageBytes
        self.purgeableBytes = max(0, availableForImportantUsageBytes - availableBytes)
        self.usedBytes = totalBytes - availableForImportantUsageBytes
        self.readAt = readAt
    }
}

extension VolumeCapacity {
    /// Memberwise init with every field given directly, for tests and decoded data.
    public init(path: String, mountPoint: String, volumeName: String, fileSystem: String, totalBytes: Int64,
                availableBytes: Int64, availableForImportantUsageBytes: Int64,
                availableForOpportunisticUsageBytes: Int64, purgeableBytes: Int64, usedBytes: Int64, readAt: Date) {
        self.path = path
        self.mountPoint = mountPoint
        self.volumeName = volumeName
        self.fileSystem = fileSystem
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.availableForImportantUsageBytes = availableForImportantUsageBytes
        self.availableForOpportunisticUsageBytes = availableForOpportunisticUsageBytes
        self.purgeableBytes = purgeableBytes
        self.usedBytes = usedBytes
        self.readAt = readAt
    }
}

public enum VolumeError: Error, Equatable, CustomStringConvertible {
    case notFound
    case unreadable(String)

    public var description: String {
        switch self {
        case .notFound: "The path does not exist."
        case .unreadable(let p): "Could not read the volume capacity for \(p)."
        }
    }
}

public enum Volumes {
    /// Reads the capacity of the volume holding `url`. Never uses cached values.
    public static func capacity(for url: URL) throws -> VolumeCapacity {
        let path = url.standardizedFileURL.path
        var st = stat()
        guard stat(path, &st) == 0 else { throw VolumeError.notFound }

        var fileURL = URL(fileURLWithPath: path)
        // Foundation caches volume values on the URL; always read them fresh.
        fileURL.removeAllCachedResourceValues()
        let values = try? fileURL.resourceValues(forKeys: [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityForOpportunisticUsageKey,
        ])
        guard let values,
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacity,
              let important = values.volumeAvailableCapacityForImportantUsage,
              let opportunistic = values.volumeAvailableCapacityForOpportunisticUsage
        else { throw VolumeError.unreadable(path) }

        var fs = statfs()
        guard statfs(path, &fs) == 0 else { throw VolumeError.unreadable(path) }
        let mountPoint = withUnsafeBytes(of: fs.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let fileSystem = withUnsafeBytes(of: fs.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }

        return VolumeCapacity(
            path: path,
            mountPoint: mountPoint,
            volumeName: values.volumeName ?? (mountPoint as NSString).lastPathComponent,
            fileSystem: fileSystem,
            totalBytes: Int64(total),
            availableBytes: Int64(available),
            availableForImportantUsageBytes: important,
            availableForOpportunisticUsageBytes: opportunistic,
            readAt: Date())
    }
}
