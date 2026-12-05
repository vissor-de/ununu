// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import os
import UnunuScan

public enum SessionEvent: Sendable {
    case clean(CleanEvent)
    case finished(HistoryEntry)
    case failed(String)
}

/// One clean from start to history: free space before, the executor's run, free space after (after the last step,
/// commands included), the snapshot count, then a history entry.
///
/// The measured gain uses really free space (`availableBytes`), never the important-usage figure, so purgeable space
/// cannot inflate it.
public struct CleanSession: Sendable {
    public let executor: CleanExecutor
    public let history: HistoryStore
    public let volume: URL
    public let readCapacity: @Sendable (URL) throws -> VolumeCapacity
    public let snapshotCount: @Sendable () async -> Int
    /// The only folder items may be emptied from: the user's Trash. Tests pass a FixtureTrash folder.
    public let trashFolder: String

    /// ~/.Trash of the real home folder.
    public static var userTrashFolder: String { ToolResolver.realHome + "/.Trash" }

    private static let logger = Logger(subsystem: "app.ununu", category: "CleanSession")

    public init(executor: CleanExecutor, history: HistoryStore, volume: URL = URL(fileURLWithPath: "/System/Volumes/Data"),
                readCapacity: @escaping @Sendable (URL) throws -> VolumeCapacity = Volumes.capacity(for:),
                snapshotCount: @escaping @Sendable () async -> Int = { (try? await Snapshots.listLocal().count) ?? 0 },
                trashFolder: String = CleanSession.userTrashFolder) {
        self.trashFolder = trashFolder
        self.executor = executor
        self.history = history
        self.volume = volume
        self.readCapacity = readCapacity
        self.snapshotCount = snapshotCount
    }

    /// Ends with `.finished(entry)`. If free space cannot be read before the clean, it ends with `.failed` and nothing
    /// runs. If the entry cannot be saved, `.failed` comes before `.finished`.
    ///
    /// `emptyTrashedItems`: after the executor finishes and before free space is read again, the items this run moved
    /// to the Trash are deleted from it for good, each only when it is directly inside `trashFolder`. Nothing else in
    /// the Trash is touched.
    public func run(_ plan: CleanPlan, cancellation: CleanCancellation? = nil,
                    emptyTrashedItems: Bool = false) -> AsyncStream<SessionEvent> {
        let cancellation = cancellation ?? CleanCancellation()
        return AsyncStream { continuation in
            let task = Task {
                await execute(plan, cancellation: cancellation, emptyTrashedItems: emptyTrashedItems) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination {
                    cancellation.cancel()
                    task.cancel()
                }
            }
        }
    }

    func execute(_ plan: CleanPlan, cancellation: CleanCancellation, emptyTrashedItems: Bool = false,
                 emit: (SessionEvent) -> Void) async {
        let before: VolumeCapacity
        do {
            before = try readCapacity(volume)
        } catch {
            emit(.failed("Free space could not be read before the clean, so nothing was cleaned: \(error)"))
            return
        }

        var report: CleanRunReport?
        for await event in executor.run(plan, cancellation: cancellation) {
            if case .finished(let finished) = event { report = finished }
            emit(.clean(event))
        }
        guard let report else {
            emit(.failed("The clean ended without a report"))
            return
        }

        let emptying = emptyTrashedItems ? await OffPool.run { [self] in emptyFromTrash(report) } : [:]
        let after = try? readCapacity(volume)
        let snapshots = await snapshotCount()
        let entry = HistoryEntry(report: report, capacityBefore: before, capacityAfter: after, snapshotCount: snapshots,
                                 emptying: emptying)
        do {
            try history.append(entry)
        } catch {
            emit(.failed("The history entry could not be saved: \(error)"))
        }
        emit(.finished(entry))
    }

    // MARK: Emptying the Trash

    static let notInTrashText = "Not in the Trash, so it was not emptied"

    /// Deletes, for good, each item of this run whose outcome is `.trashed(trashPath)`, and nothing else: only paths
    /// the run itself reported, and each only when `isDirectlyInside(trashFolder)`. Deletion goes through
    /// `executor.fileOps.deleteRecursively`, which refuses symlinks and never follows them. A failure is recorded and
    /// the rest go on.
    func emptyFromTrash(_ report: CleanRunReport) -> [String: TrashEmptying] {
        var results: [String: TrashEmptying] = [:]
        let trash = Self.resolvedFolder(trashFolder)
        for itemReport in report.steps.flatMap(\.items) {
            guard case .trashed(let trashPath) = itemReport.outcome, case .trash = itemReport.item.method else { continue }
            guard let trash, Self.isDirectlyInside(trashPath, folder: trash) else {
                Self.logger.error("Refused to empty \(trashPath, privacy: .public): not directly inside \(self.trashFolder, privacy: .public)")
                results[trashPath] = .failed(Self.notInTrashText, leftAt: nil)
                continue
            }
            do {
                try executor.fileOps.deleteRecursively(trashPath)
                results[trashPath] = .emptied
            } catch let error as FileOperationError {
                Self.logger.error("Emptying \(trashPath, privacy: .public) failed: \(error.description, privacy: .public)")
                if case .removeFailed(let renamed, _) = error {
                    results[trashPath] = .failed(error.description, leftAt: renamed)
                } else {
                    results[trashPath] = .failed(error.description, leftAt: nil)
                }
            } catch {
                Self.logger.error("Emptying \(trashPath, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                results[trashPath] = .failed(String(describing: error), leftAt: nil)
            }
        }
        return results
    }

    /// The folder with every symlink in it resolved, or nil when it does not exist or is not a folder.
    fileprivate static func resolvedFolder(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        let result = String(cString: resolved)
        var info = stat()
        guard lstat(result, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        return result
    }

    /// True when `path` is an absolute path whose parent folder, resolved, is `folder` (already resolved), and whose
    /// own name is a real name. The item itself is not resolved: a symlink is refused later, never followed. No
    /// `.` or `..` anywhere, so the path cannot climb out.
    fileprivate static func isDirectlyInside(_ path: String, folder: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard !components.isEmpty, !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return false }
        let name = (path as NSString).lastPathComponent
        guard !name.isEmpty, name != "/" else { return false }
        guard let parent = resolvedFolder((path as NSString).deletingLastPathComponent) else { return false }
        return parent == folder
    }
}
