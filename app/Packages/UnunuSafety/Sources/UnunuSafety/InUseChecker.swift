// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules

// In-use decisions, docs/04-safety-model.md "In use". An item in use is shown greyed out with its reasons and
// cannot be selected until they are gone.

public enum InUseReason: Sendable, Codable, Equatable {
    case appRunning(name: String)
    case processRunning(name: String)
    case workingInProject(processName: String, pid: Int32)
    /// Days since the newest change. -1 when the date is unknown.
    case recentlyChanged(days: Int)
    /// The newest runtime of its group (platform plus device suffix). `device` names the device type of a
    /// device-specific runtime; `build` is set only when another kept runtime would read the same.
    case newestRuntime(platform: String, version: String, device: String? = nil, build: String? = nil)
    case runtimeBooted(platform: String, version: String)

    public var plainText: String {
        switch self {
        case .appRunning(let name): "\(name) is open"
        case .processRunning(let name): "\(name) is running"
        case .workingInProject(let processName, _): "\(processName) is working in this project"
        case .recentlyChanged(let days):
            switch days {
            case ..<0: "Change date unknown"
            case 0: "Changed today"
            case 1: "Changed 1 day ago"
            default: "Changed \(days) days ago"
            }
        case .newestRuntime(let platform, let version, let device, let build):
            platform == "unknown" ? Self.unmatchedRuntime
                : "Newest \(platform) runtime\(device.map { " for \($0)" } ?? "") (\(version)\(build.map { ", \($0)" } ?? ""))"
        case .runtimeBooted: "Used by a running simulator"
        }
    }
}

extension InUseReason {
    static let unmatchedRuntime = "Could not be matched to a simulator runtime"
    /// A runtime that is kept because it could not be matched, or its devices could not be read.
    public static let unknownRuntime = InUseReason.newestRuntime(platform: "unknown", version: "unknown")
}

public enum InUseState: Sendable, Codable, Equatable {
    case free
    case inUse([InUseReason])
}

/// Decides whether a match is in use from a snapshot. Pure: it reads no disk and no processes.
public struct InUseChecker: Sendable {
    public let snapshot: SystemSnapshot
    public let now: Date

    public init(snapshot: SystemSnapshot, now: Date) {
        self.snapshot = snapshot
        self.now = now
    }

    /// Every reason that applies, in this order: apps, named processes, processes working in the project,
    /// recent changes, simulator runtimes.
    public func state(for result: RuleMatchResult, rule: Rule) -> InUseState {
        var reasons: [InUseReason] = []

        // a. Apps
        var seenApps = Set<String>()
        for process in snapshot.processes {
            guard let bundleId = process.appBundleId, rule.inUse.matchesBundleId(bundleId),
                  seenApps.insert(bundleId).inserted else { continue }
            reasons.append(.appRunning(name: process.appName ?? bundleId))
        }

        // b. Named processes
        var seenNames = Set<String>()
        for process in snapshot.processes {
            let names = process.processNames
            for name in rule.inUse.processes where names.contains(name) && seenNames.insert(name).inserted {
                reasons.append(.processRunning(name: name))
            }
        }

        // c. Working in this project: per project, by each process's working folder.
        if let projectPath = result.projectPath {
            let project = SafetyGuard.normalize(projectPath), item = SafetyGuard.normalize(result.path)
            var seenPids = Set<Int32>()
            for process in snapshot.processes {
                guard let cwd = process.cwd.map(SafetyGuard.normalize),
                      SafetyGuard.isSameOrInside(cwd, project) || SafetyGuard.isSameOrInside(cwd, item),
                      seenPids.insert(process.pid).inserted else { continue }
                reasons.append(.workingInProject(processName: process.name, pid: process.pid))
            }
        }

        // d. Staleness
        if !result.isStale(staleDays: rule.inUse.staleDays, now: now) {
            let newest = [result.newestModification, result.projectNewestModification].compactMap { $0 }.max()
            reasons.append(.recentlyChanged(days: newest.map(daysSince) ?? -1))
        }

        // e. Simulator runtimes
        reasons += runtimeReasons(SafetyGuard.normalize(result.path))

        return reasons.isEmpty ? .free : .inUse(reasons)
    }

    /// Protected runtimes (docs/04 "Simulator runtimes"):
    /// - the newest runtime of each group, a group being the platform plus the device suffix of the runtime
    ///   identifier ("-iPhone19-4"; no suffix is a group of its own). Versions compare numerically, a higher build wins
    ///   a tie. Any other runtime has a newer one in its group, so the devices that depend on it keep working;
    /// - a runtime with a booted simulator;
    /// - a runtime whose devices cannot be read (or that has no runtime identifier to match devices by), and a
    ///   runtime-like path that maps to no runtime: "Could not be matched to a simulator runtime".
    private func runtimeReasons(_ path: String) -> [InUseReason] {
        let covered = runtimes(covering: path)
        if covered.isEmpty {
            return Self.looksLikeRuntime(path) ? [.unknownRuntime] : []
        }
        var reasons: [InUseReason] = []
        func add(_ reason: InUseReason) { if !reasons.contains(reason) { reasons.append(reason) } }
        let kept = keptRuntimes()
        for runtime in covered {
            guard let kept else { add(.unknownRuntime); continue }
            if let reason = kept[runtime.identifier] { add(reason) }
        }
        for runtime in covered where snapshot.bootedRuntimeIdentifiers.contains(runtime.identifier) {
            add(.runtimeBooted(platform: runtime.platform, version: runtime.version))
        }
        return reasons
    }

    /// The reason for every runtime kept as the newest of its group, by identifier; a runtime without a runtime
    /// identifier is kept as unmatched. Nil when the devices could not be read: every runtime is then kept.
    private func keptRuntimes() -> [String: InUseReason]? {
        guard let devices = snapshot.simulatorDevices else { return nil }
        var kept: [String: InUseReason] = [:]
        var newest: [String: SimulatorRuntime] = [:]
        for runtime in snapshot.runtimes {
            guard let runtimeIdentifier = runtime.runtimeIdentifier else {
                kept[runtime.identifier] = .unknownRuntime
                continue
            }
            let group = Self.runtimeGroup(runtime, runtimeIdentifier: runtimeIdentifier)
            if let current = newest[group], !Self.isNewer(runtime, than: current) { continue }
            newest[group] = runtime
        }
        let reasons = newest.values.map { runtime -> (SimulatorRuntime, InUseReason) in
            let suffix = runtime.runtimeIdentifier.flatMap(SystemSnapshotter.deviceSuffix(runtimeIdentifier:))
            let device = suffix.map { devices.namesBySuffix[$0] ?? $0 }
            return (runtime, .newestRuntime(platform: runtime.platform, version: runtime.version, device: device))
        }
        // Two kept runtimes that would read the same also show their build.
        let texts = Dictionary(grouping: reasons.map(\.1.plainText), by: { $0 }).mapValues(\.count)
        for (runtime, reason) in reasons {
            guard texts[reason.plainText, default: 0] > 1,
                  case .newestRuntime(let platform, let version, let device, _) = reason else {
                kept[runtime.identifier] = reason
                continue
            }
            kept[runtime.identifier] = .newestRuntime(platform: platform, version: version, device: device, build: runtime.build)
        }
        return kept
    }

    /// The platform and the device suffix: "iOS" for the general runtime, "iOS-iPhone19-4" for a device-specific one.
    static func runtimeGroup(_ runtime: SimulatorRuntime, runtimeIdentifier: String) -> String {
        let suffix = SystemSnapshotter.deviceSuffix(runtimeIdentifier: runtimeIdentifier)
        return runtime.platform + (suffix.map { "-" + $0 } ?? "")
    }

    /// Newer version, numerically; at the same version, the higher build; at the same build, the lower identifier, so
    /// the choice never depends on the list's order.
    static func isNewer(_ a: SimulatorRuntime, than b: SimulatorRuntime) -> Bool {
        switch SystemSnapshotter.compareVersions(a.version, b.version) {
        case .orderedDescending: return true
        case .orderedAscending: return false
        case .orderedSame:
            switch SystemSnapshotter.compareBuilds(a.build, b.build) {
            case .orderedDescending: return true
            case .orderedAscending: return false
            case .orderedSame: return a.identifier < b.identifier
            }
        }
    }

    /// The runtimes a path maps to: the runtime whose folder is the path or contains it, and every runtime inside the
    /// path. UnunuActions fills in `{runtimeIdentifier}` from this same mapping.
    public func runtimes(covering path: String) -> [SimulatorRuntime] {
        let path = SafetyGuard.normalize(path)
        return snapshot.runtimes.filter { runtime in
            guard let runtimePath = runtime.path.map(SafetyGuard.normalize) else { return false }
            return SafetyGuard.isSameOrInside(path, runtimePath) || SafetyGuard.isInside(runtimePath, path)
        }
    }

    /// A simulator runtime asset or image: a component naming a simulator runtime asset type, a .simruntime bundle,
    /// or CoreSimulator's runtime volumes and images.
    fileprivate static func looksLikeRuntime(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.hasSuffix("SimulatorRuntime") || $0.hasSuffix(".simruntime") }
            || SafetyGuard.isSameOrInside(path, "/Library/Developer/CoreSimulator/Volumes")
            || SafetyGuard.isSameOrInside(path, "/Library/Developer/CoreSimulator/Cryptex")
            || SafetyGuard.isSameOrInside(path, "/Library/Developer/CoreSimulator/Images")
    }

    /// Whole days, counted on whole seconds: file dates round-trip with nanosecond noise, so 2 days minus a few
    /// nanoseconds still reads as 2 days.
    fileprivate func daysSince(_ date: Date) -> Int {
        max(0, Int(now.timeIntervalSince(date).rounded()) / 86_400)
    }

    static func lastComponent(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}
