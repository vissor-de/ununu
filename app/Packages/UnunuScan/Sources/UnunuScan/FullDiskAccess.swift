// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation

public enum FullDiskAccessStatus: String, Codable, Sendable {
    case granted
    case denied
    case unknown
}

/// What happened when one protected path was opened.
public enum ProbeOutcome: String, Codable, Sendable {
    /// open(2) succeeded. The descriptor is closed at once; contents are never read.
    case readable
    /// EPERM: macOS privacy protection (TCC) refused it.
    case deniedByPrivacy
    /// EACCES: ordinary file permissions refused it.
    case deniedByPermissions
    /// ENOENT or ENOTDIR.
    case missing
    case otherError
}

public struct ProbeResult: Codable, Sendable, Equatable {
    public var path: String
    public var outcome: ProbeOutcome

    public init(path: String, outcome: ProbeOutcome) {
        self.path = path
        self.outcome = outcome
    }
}

/// Detects whether the running process has Full Disk Access by opening paths that macOS protects.
/// Never reads contents, never writes, never descends into a folder.
public enum FullDiskAccess {
    /// Home-relative paths that only a process with Full Disk Access may open, in probe order.
    public static let probePaths: [String] = [
        "Library/Application Support/com.apple.TCC/TCC.db",
        "Library/Safari",
        "Library/Mail",
        "Library/Containers/com.apple.Safari",
        "Library/Messages",
    ]

    /// System Settings, Privacy & Security, Full Disk Access. Opened by the UI later.
    public static let settingsURL: URL = {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        guard let url = URL(string: address) else { preconditionFailure("invalid System Settings URL") }
        return url
    }()

    public static func probe(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [ProbeResult] {
        probePaths.map { relative in
            let path = home.appendingPathComponent(relative).path
            return ProbeResult(path: path, outcome: open(path, directory: isDirectoryProbe(relative)))
        }
    }

    /// Granted if any probe is readable; denied if none is and at least one was refused by privacy; else unknown.
    public static func evaluate(_ results: [ProbeResult]) -> FullDiskAccessStatus {
        if results.contains(where: { $0.outcome == .readable }) { return .granted }
        if results.contains(where: { $0.outcome == .deniedByPrivacy }) { return .denied }
        return .unknown
    }

    public static func status(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> FullDiskAccessStatus {
        evaluate(probe(home: home))
    }

    /// Yields the current status at once, then polls every `interval` and yields only changes.
    /// macOS sends no notification when access is granted, so polling is the only way.
    public static func updates(interval: Duration = .seconds(1),
                               home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AsyncStream<FullDiskAccessStatus> {
        updates(interval: interval) { status(home: home) }
    }

    /// Same as above with the check injected, for tests.
    static func updates(interval: Duration, check: @escaping @Sendable () -> FullDiskAccessStatus) -> AsyncStream<FullDiskAccessStatus> {
        AsyncStream { continuation in
            let task = Task {
                var last = check()
                continuation.yield(last)
                while !Task.isCancelled {
                    do { try await Task.sleep(for: interval) } catch { break }
                    let current = check()
                    if current != last {
                        last = current
                        continuation.yield(current)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Internals

    fileprivate static func isDirectoryProbe(_ relative: String) -> Bool {
        !relative.hasSuffix(".db")
    }

    /// Opens the path itself and closes it at once. Nothing is read.
    static func open(_ path: String, directory: Bool) -> ProbeOutcome {
        let flags = O_RDONLY | O_CLOEXEC | (directory ? O_DIRECTORY : 0)
        let fd = Darwin.open(path, flags)
        if fd >= 0 {
            close(fd)
            return .readable
        }
        switch errno {
        case EPERM: return .deniedByPrivacy
        case EACCES: return .deniedByPermissions
        case ENOENT, ENOTDIR: return .missing
        default: return .otherError
        }
    }
}
