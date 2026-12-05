// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Observation
import UnunuScan

/// Free space of the data volume as the screens show it: what Finder shows (volumeAvailableCapacityForImportantUsageKey
/// of /System/Volumes/Data), rounded down with ByteSize so it never overstates.
struct FreeSpace: Equatable, Sendable {
    /// What Finder and macOS Settings show as available (availableForImportantUsage).
    var freeBytes: Int64
    var totalBytes: Int64

    init(freeBytes: Int64, totalBytes: Int64) {
        self.freeBytes = max(0, freeBytes)
        self.totalBytes = max(0, totalBytes)
    }

    init(_ capacity: VolumeCapacity) {
        self.init(freeBytes: capacity.availableForImportantUsageBytes, totalBytes: capacity.totalBytes)
    }

    /// For example "83.2 GB", rounded down.
    var freeText: String { EdgeStates.freeText(freeBytes) }
    /// For example "494.4 GB".
    var totalText: String { ByteSize(totalBytes).text }
    /// "83.2 GB free of 494.4 GB".
    var summary: String { "\(freeText) free of \(totalText)" }

    /// Between 0 and 1.
    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, 1 - Double(freeBytes) / Double(totalBytes)))
    }

    /// Whether segment `index` of `count` shows used space, the way design/source/Overview.html fills it.
    func isUsed(segment index: Int, of count: Int) -> Bool {
        Double(index) / Double(count) < usedFraction
    }
}

/// The only source of displayed free space. Reads the data volume once as soon as polling starts, then every 5
/// seconds; AppModel turns polling on only while Ununu is the active app and one of its windows can be seen, so it
/// never reads in the background. Reads once more after a clean, a Put back, a Large
/// files Move to Trash and a scan. Measured gains do not come from here: they use really free space (availableBytes)
/// in CleanSession and LargeFileTrash.
@MainActor
@Observable
final class FreeSpaceMonitor {
    enum Trigger: Equatable, Sendable {
        case launch, activated, poll, clean, putBack, largeFileTrashed, scan
    }

    nonisolated static let interval: Duration = .seconds(5)
    /// The startup volume's data volume, whose free space Finder shows.
    nonisolated static let dataVolume = URL(fileURLWithPath: "/System/Volumes/Data")

    /// The last reading. Replaced only when a figure changed, so screens do not redraw every 5 seconds for nothing.
    private(set) var capacity: VolumeCapacity?
    /// Ununu is the active app: the monitor polls.
    private(set) var isActive = false
    /// Why the last read happened, and how many reads there were (for tests and logs).
    @ObservationIgnored private(set) var lastTrigger: Trigger?
    @ObservationIgnored private(set) var readCount = 0

    /// Called after a reading that changed a figure.
    @ObservationIgnored var onChange: ((VolumeCapacity) -> Void)?

    @ObservationIgnored private let read: @Sendable () throws -> VolumeCapacity
    @ObservationIgnored private let interval: Duration
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init(interval: Duration = FreeSpaceMonitor.interval,
         read: @escaping @Sendable () throws -> VolumeCapacity = { try Volumes.capacity(for: FreeSpaceMonitor.dataVolume) }) {
        self.interval = interval
        self.read = read
    }

    var freeSpace: FreeSpace? { capacity.map(FreeSpace.init) }
    /// Finder's free figure, unrounded (screens round it down when they show it).
    var freeBytes: Int64? { capacity.map { max(0, $0.availableForImportantUsageBytes) } }
    var isPolling: Bool { pollTask != nil }

    /// Polling on (reads at once, then every 5 seconds) or off (stops, nothing reads until it is on again).
    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        pollTask?.cancel()
        pollTask = nil
        guard active else { return }
        let interval = self.interval
        pollTask = Task { [weak self] in
            await self?.refresh(after: .activated)
            while !Task.isCancelled {
                do { try await Task.sleep(for: interval) } catch { break }
                guard let self, self.isActive else { break }
                await self.refresh(after: .poll)
            }
        }
    }

    /// Reads now, off the main thread. A failed read keeps the last value.
    func refresh(after trigger: Trigger) async {
        lastTrigger = trigger
        readCount += 1
        let read = self.read
        guard let fresh = await Task.detached(priority: .utility, operation: { try? read() }).value else { return }
        guard Self.differs(capacity, fresh) else { return }
        capacity = fresh
        onChange?(fresh)
    }

    /// The figures screens show; the read time alone is no change.
    fileprivate static func differs(_ old: VolumeCapacity?, _ new: VolumeCapacity) -> Bool {
        guard let old else { return true }
        return old.availableForImportantUsageBytes != new.availableForImportantUsageBytes
            || old.availableBytes != new.availableBytes || old.totalBytes != new.totalBytes
    }
}
