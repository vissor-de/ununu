// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// The areas of the Overview screen (docs/05, Overview), in display order.
public enum Area: String, Codable, Sendable, CaseIterable {
    case apps
    case projects
    case userFiles
    case libraryAndAppData
    case developerTools
    case creativeTools
    case downloads
    case trash
    case otherUsers
    case systemAndMacOS
    case snapshots
    case free

    public var displayName: String {
        switch self {
        case .apps: "Apps"
        case .projects: "Your projects"
        case .userFiles: "Your files"
        case .libraryAndAppData: "Library and app data"
        case .developerTools: "Developer tools"
        case .creativeTools: "Creative tools"
        case .downloads: "Downloads"
        case .trash: "Trash"
        case .otherUsers: "Other users"
        case .systemAndMacOS: "System and macOS managed"
        case .snapshots: "Snapshots"
        case .free: "Free"
        }
    }
}

/// One of the largest things in an area.
public struct AreaItem: Codable, Sendable, Equatable {
    public var path: String
    /// Bytes inside `path` that were assigned to this area.
    public var bytes: Int64

    public init(path: String, bytes: Int64) {
        self.path = path
        self.bytes = bytes
    }
}

public struct AreaUsage: Codable, Sendable, Equatable {
    public var area: Area
    /// Nil only for snapshots, whose size cannot be measured.
    public var bytes: Int64?
    /// Up to 5 largest retained nodes assigned to this area; never a node and its own descendant.
    public var largest: [AreaItem]

    public init(area: Area, bytes: Int64?, largest: [AreaItem]) {
        self.area = area
        self.bytes = bytes
        self.largest = largest
    }
}

public struct DiskOverview: Codable, Sendable, Equatable {
    /// In `Area` order. `otherUsers` is left out when it is 0.
    public var areas: [AreaUsage]
    public var capacity: VolumeCapacity
    public var snapshotCount: Int
    /// Bytes measured by the scan (root allocated size, each inode once).
    public var scannedBytes: Int64
    /// Used space the scan could not see (System, Preboot, VM and update volumes). Added to systemAndMacOS.
    public var unmeasuredBytes: Int64
    /// Scanned bytes above what the volume reports as used. Reported, never hidden.
    public var overcountBytes: Int64
    /// True when anything was unreadable or Full Disk Access is not granted.
    public var partial: Bool
    public var unreadableCount: Int
    public var scannedAt: Date
    public var duration: TimeInterval
    /// Full Disk Access of the scanning process, read before the scan started.
    public var fullDiskAccess: FullDiskAccessStatus

    public init(areas: [AreaUsage], capacity: VolumeCapacity, snapshotCount: Int, scannedBytes: Int64,
                unmeasuredBytes: Int64, overcountBytes: Int64, partial: Bool, unreadableCount: Int,
                scannedAt: Date, duration: TimeInterval, fullDiskAccess: FullDiskAccessStatus = .unknown) {
        self.areas = areas
        self.capacity = capacity
        self.snapshotCount = snapshotCount
        self.scannedBytes = scannedBytes
        self.unmeasuredBytes = unmeasuredBytes
        self.overcountBytes = overcountBytes
        self.partial = partial
        self.unreadableCount = unreadableCount
        self.scannedAt = scannedAt
        self.duration = duration
        self.fullDiskAccess = fullDiskAccess
    }

    public func usage(_ area: Area) -> AreaUsage? {
        areas.first { $0.area == area }
    }
}
