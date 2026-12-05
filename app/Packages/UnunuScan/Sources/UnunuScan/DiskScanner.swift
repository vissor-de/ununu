// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// The overview of a whole-disk scan plus the full retained tree it was built from.
public struct WholeDiskScan: Codable, Sendable, Equatable {
    public var overview: DiskOverview
    public var tree: ScanNode

    public init(overview: DiskOverview, tree: ScanNode) {
        self.overview = overview
        self.tree = tree
    }
}

/// Scans the whole startup disk and groups it into areas.
public enum DiskScanner {
    public static let dataRoot = "/System/Volumes/Data"

    public static func scanWholeDisk(progress: (@Sendable (ScanProgress) -> Void)? = nil) async throws -> WholeDiskScan {
        // "/" is the sealed system volume; the home folder and everything writable live on the Data volume.
        let context = OverviewContext(dataRoot: dataRoot, home: dataRoot + NSHomeDirectory(), projectRoots: nil)
        let fullDiskAccess = FullDiskAccess.status()
        let walker = DirectoryWalker(options: OverviewBuilder.scanOptions())
        let scan = try await walker.scan(URL(fileURLWithPath: dataRoot), progress: progress)
        let capacity = try Volumes.capacity(for: URL(fileURLWithPath: dataRoot))
        let snapshots = (try? await Snapshots.listLocal(volume: "/")) ?? []
        let overview = OverviewBuilder.build(scan: scan, capacity: capacity, snapshots: snapshots, context: context,
                                             fullDiskAccess: fullDiskAccess)
        return WholeDiskScan(overview: overview, tree: scan.root)
    }
}
