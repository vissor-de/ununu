// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import os
import UnunuRules
import UnunuSafety
import UnunuScan

/// Moves one large file the user picked on Large files to the Trash, and records it in history.
///
/// The only removal Ununu makes outside a clean plan. It never deletes, and only ever touches a path the finder
/// returned in this app session. Right before the move it checks, read-only:
/// 1. the path is one of `knownPaths` (what LargeFileFinder returned this session);
/// 2. it is still a regular file (or a virtual machine bundle folder the finder listed as one item), not a symlink;
/// 3. it is inside the home folder;
/// 4. `SafetyGuard.checkUserFile` (the docs/04 deny list: protected locations, media libraries, .git, apps, symlinks);
/// 5. git does not track it, and it is not inside a repository git could not check (`checkUserFileGit`);
/// 6. no process has it (or, for a folder item, a file inside it) open (`OpenFiles`, proc_listpidspath).
/// Free space is read before and after, as CleanSession does, and one history entry with one item is written:
/// rule id "large-file", rule name "Large file", method trash.
public struct LargeFileTrash: Sendable {
    public static let ruleId = "large-file"
    public static let ruleName = "Large file"

    public let fileOps: any FileOperations
    public let history: HistoryStore
    public let safetyGuard: SafetyGuard
    public let volume: URL
    public let readCapacity: @Sendable (URL) throws -> VolumeCapacity
    public let snapshotCount: @Sendable () async -> Int
    /// Who has the file open; `OpenFiles.users` outside tests.
    public let openBy: @Sendable (String, Bool) -> [InUseReason]

    private static let logger = Logger(subsystem: "app.ununu", category: "LargeFileTrash")

    public init(fileOps: any FileOperations = LiveFileOperations(), history: HistoryStore = .standard,
                safetyGuard: SafetyGuard = SafetyGuard(), volume: URL = URL(fileURLWithPath: "/System/Volumes/Data"),
                readCapacity: @escaping @Sendable (URL) throws -> VolumeCapacity = Volumes.capacity(for:),
                snapshotCount: @escaping @Sendable () async -> Int = { (try? await Snapshots.listLocal().count) ?? 0 },
                openBy: @escaping @Sendable (String, Bool) -> [InUseReason] = OpenFiles.users(of:isFolder:)) {
        self.fileOps = fileOps
        self.history = history
        self.safetyGuard = safetyGuard
        self.volume = volume
        self.readCapacity = readCapacity
        self.snapshotCount = snapshotCount
        self.openBy = openBy
    }

    public enum Refusal: Error, Equatable, CustomStringConvertible {
        case notFoundThisSession
        case notARegularFile
        case outsideHome
        case denied(DenyReason)
        case capacityUnreadable
        case moveFailed(String)

        public var description: String {
            switch self {
            case .notFoundThisSession: "Ununu did not find this file in this search, so it was left alone"
            case .notARegularFile: "No longer a regular file, so it was left alone"
            case .outsideHome: "Outside your home folder, so it was left alone"
            case .denied(.missing): "This file no longer exists"
            case .denied(let reason): reason.plainText + ", so it was left alone"
            case .capacityUnreadable: "Free space could not be read, so nothing was moved"
            case .moveFailed(let message): message
            }
        }
    }

    public struct Moved: Sendable, Equatable {
        public var trashPath: String
        public var entry: HistoryEntry
        /// Set when the move worked but history could not be saved.
        public var historyError: String?
    }

    /// The read-only check, in order. Nil when the file may be moved.
    public func refusal(for path: String, knownPaths: Set<String>, isFolderItem: Bool = false) -> Refusal? {
        guard knownPaths.contains(path) else { return .notFoundThisSession }
        var st = stat()
        guard lstat(path, &st) == 0 else { return .denied(.missing) }
        switch st.st_mode & S_IFMT {
        case S_IFREG:
            break
        case S_IFDIR where isFolderItem && LargeFileFinder.itemFolderExtensions.contains((path as NSString).pathExtension.lowercased()):
            break
        case S_IFLNK:
            return .denied(.symlink)
        default:
            return .notARegularFile
        }
        let home = safetyGuard.home
        guard path.hasPrefix(home + "/") else { return .outsideHome }
        if let reason = safetyGuard.checkUserFile(path) {
            return reason == .outsideAllowedRoots ? .outsideHome : .denied(reason)
        }
        if let reason = safetyGuard.checkUserFileGit(path) { return .denied(reason) }
        let users = openBy(path, isFolderItem)
        if !users.isEmpty { return .denied(.inUse(users)) }
        return nil
    }

    /// Checks, moves to the Trash, measures and writes history. Never deletes.
    public func moveToTrash(_ file: LargeFile, knownPaths: Set<String>, now: @Sendable () -> Date = Date.init) async -> Result<Moved, Refusal> {
        // The check may wait for git, and the move may take long for a big folder item: both run off the pool.
        if let refusal = await OffPool.run({ [self] in refusal(for: file.path, knownPaths: knownPaths, isFolderItem: file.isFolder) }) {
            Self.logger.info("Refused to move a large file to the Trash: \(refusal.description, privacy: .public)")
            return .failure(refusal)
        }
        let before: VolumeCapacity
        do { before = try readCapacity(volume) } catch { return .failure(.capacityUnreadable) }

        let started = now()
        let trashPath: String
        do {
            trashPath = try await OffPool.run { [fileOps] in try fileOps.moveToTrash(file.path) }
        } catch let error as FileOperationError {
            return .failure(.moveFailed(error.description))
        } catch {
            return .failure(.moveFailed("Could not move it to the Trash: \(error.localizedDescription)"))
        }
        let finished = now()

        let after = try? readCapacity(volume)
        let snapshots = await snapshotCount()
        let report = Self.report(for: file, trashPath: trashPath, startedAt: started, finishedAt: finished)
        let entry = HistoryEntry(report: report, capacityBefore: before, capacityAfter: after, snapshotCount: snapshots)
        var historyError: String?
        do { try history.append(entry) } catch { historyError = "The history entry could not be saved: \(error)" }
        return .success(Moved(trashPath: trashPath, entry: entry, historyError: historyError))
    }

    /// The rule a large file is recorded under in history. It matches nothing: there is no rule for personal files.
    public static let rule = Rule(
        id: ruleId, name: ruleName, category: .downloads, explain: "A large file you chose on Large files.",
        after: "It is in the Trash until you empty it.", safety: .review, stage: 4, source: "Large files",
        match: .path(PathMatch(paths: [])), action: RuleAction(preferred: .trash))

    /// A one-step, one-item run report, so the history entry is built exactly as a clean's is.
    static func report(for file: LargeFile, trashPath: String, startedAt: Date, finishedAt: Date) -> CleanRunReport {
        let result = RuleMatchResult(ruleId: ruleId, path: file.path, kind: file.isFolder ? .folder : .file,
                                     allocatedSize: file.allocatedSize, fileCount: 1, newestModification: nil,
                                     fullyReadable: true)
        let item = PlanItem(selected: SelectedItem(result: result, rule: rule), method: .trash)
        let itemReport = ItemReport(item: item, outcome: .trashed(trashPath: trashPath), startedAt: startedAt, finishedAt: finishedAt)
        let step = PlanStep(stage: 4, kind: .files, ruleId: ruleId, items: [item])
        return CleanRunReport(steps: [StepReport(stepIndex: 0, step: step, command: nil, items: [itemReport])],
                              skippedBeforeRun: [], startedAt: startedAt, finishedAt: finishedAt, cancelled: false,
                              removedBytesEstimate: file.allocatedSize)
    }
}
