// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules
import UnunuSafety
import UnunuScan

/// What ScanController reads from the system: the disk scan, the rule matches, free space, Full Disk Access and the
/// running processes. `live` is the real Mac; tests pass fakes, so they never read the real disk or home folder.
struct ScanEngine: Sendable {
    var scanDisk: @Sendable () -> AsyncStream<ScanUpdate>
    /// Sends the match events and returns once matching is over (ScanController.findMatches).
    var findMatches: @Sendable (_ settings: ScanSettings?, _ events: AsyncStream<ScanController.MatchEvent>.Continuation) async -> Void
    var readCapacity: @Sendable () -> VolumeCapacity?
    var fullDiskAccess: @Sendable () async -> FullDiskAccessStatus
    var takeSnapshot: @Sendable () async -> SystemSnapshot

    static let live = ScanEngine(
        scanDisk: { DiskScanner.scanWithCache(cache: .standard) },
        findMatches: { settings, events in
            let rulesURL = Bundle.main.url(forResource: "rules", withExtension: "json")
            let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
            await ScanController.findMatches(rulesURL: rulesURL, appVersion: appVersion, settings: settings, events: events)
        },
        readCapacity: { try? Volumes.capacity(for: FreeSpaceMonitor.dataVolume) },
        fullDiskAccess: { await Task.detached(priority: .userInitiated) { FullDiskAccess.status() }.value },
        takeSnapshot: { await SystemSnapshotter.take(includeRuntimes: true) })
}
