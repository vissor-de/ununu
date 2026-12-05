// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import os

public enum SnapshotKind: String, Sendable, Codable, Equatable {
    case timeMachine
    case other
}

/// A local APFS snapshot as listed by tmutil. Its size cannot be measured reliably from user space,
/// so there is deliberately no size field.
public struct LocalSnapshot: Sendable, Equatable, Codable {
    /// Full name as tmutil prints it.
    public var name: String
    /// From the YYYY-MM-DD-HHMMSS part of the name, in the local time zone. Nil if the name has no date.
    public var date: Date?
    public var kind: SnapshotKind

    public init(name: String, date: Date?, kind: SnapshotKind) {
        self.name = name
        self.date = date
        self.kind = kind
    }
}

public enum SnapshotError: Error, Equatable, CustomStringConvertible {
    case commandFailed(exitCode: Int32, stderr: String)
    case timedOut
    case toolMissing

    public var description: String {
        switch self {
        case .commandFailed(let code, let stderr): "tmutil failed with exit code \(code): \(stderr)"
        case .timedOut: "tmutil did not answer within 10 seconds."
        case .toolMissing: "/usr/bin/tmutil is missing."
        }
    }
}

public enum Snapshots {
    fileprivate static let tmutilPath = "/usr/bin/tmutil"
    static let timeout: TimeInterval = 10

    /// Parses `tmutil listlocalsnapshots` output. Newest first; undated last, by name.
    public static func parseTmutilOutput(_ text: String) -> [LocalSnapshot] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let datePattern = #/\d{4}-\d{2}-\d{2}-\d{6}/#

        var snapshots: [LocalSnapshot] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("Snapshots for"),
                  !line.contains(where: \.isWhitespace), line.contains(".")
            else { continue }

            let date = line.firstMatch(of: datePattern).flatMap { formatter.date(from: String(line[$0.range])) }
            let kind: SnapshotKind = line.hasPrefix("com.apple.TimeMachine.") ? .timeMachine : .other
            snapshots.append(LocalSnapshot(name: line, date: date, kind: kind))
        }

        return snapshots.sorted { a, b in
            switch (a.date, b.date) {
            case let (da?, db?): da != db ? da > db : a.name < b.name
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): a.name < b.name
            }
        }
    }

    /// Runs `/usr/bin/tmutil listlocalsnapshots <volume>` on its own thread, with a 10 second timeout.
    public static func listLocal(volume: String = "/") async throws -> [LocalSnapshot] {
        guard FileManager.default.isExecutableFile(atPath: tmutilPath) else { throw SnapshotError.toolMissing }
        let output = try await run(tmutilPath, ["listlocalsnapshots", volume], timeout: timeout)
        return parseTmutilOutput(output)
    }

    /// Runs a tool without a shell, off the cooperative pool. Returns stdout.
    static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try runBlocking(tool, arguments, timeout: timeout) })
            }
        }
    }

    private static func runBlocking(_ tool: String, _ arguments: [String], timeout: TimeInterval) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let stdout = Pipe(), stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice

        do { try process.run() } catch { throw SnapshotError.toolMissing }

        // Read both pipes fully and at the same time, so a full pipe can never block the tool.
        let readers = DispatchGroup()
        let collected = OSAllocatedUnfairLock(initialState: (out: Data(), err: Data()))
        DispatchQueue.global().async(group: readers) {
            let data = stdout.fileHandleForReading.readDataToEndOfFile()
            collected.withLock { $0.out = data }
        }
        DispatchQueue.global().async(group: readers) {
            let data = stderr.fileHandleForReading.readDataToEndOfFile()
            collected.withLock { $0.err = data }
        }

        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let watchdog = DispatchWorkItem {
            guard process.isRunning else { return }
            timedOut.withLock { $0 = true }
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)

        process.waitUntilExit()
        watchdog.cancel()
        readers.wait()

        if timedOut.withLock({ $0 }) { throw SnapshotError.timedOut }
        let (out, err) = collected.withLock { ($0.out, $0.err) }
        guard process.terminationStatus == 0 else {
            throw SnapshotError.commandFailed(
                exitCode: process.terminationStatus,
                stderr: String(decoding: err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return String(decoding: out, as: UTF8.self)
    }
}
