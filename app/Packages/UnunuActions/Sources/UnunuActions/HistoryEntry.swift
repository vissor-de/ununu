// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules
import UnunuScan

// One history entry per clean: what was planned, what happened to each item, and the gain measured on the volume.
// docs/04-safety-model.md "History and undo", docs/02-scan-engine.md "Real gain, measured".

public enum HistoryMethod: String, Sendable, Codable, Equatable {
    case trash, delete, command
}

public struct HistoryItem: Sendable, Codable, Equatable {
    public var id: UUID
    public var ruleId: String
    public var ruleName: String
    public var path: String
    public var allocatedSize: Int64
    public var method: HistoryMethod
    public var outcome: ItemOutcome
    /// Where the item went, for trashed items.
    public var trashPath: String?
    /// How to get it back, such as "npm install".
    public var regenerate: String?
    /// Executable plus arguments, for command items.
    public var command: String?
    /// Set when the item was put back from the Trash.
    public var restoredAt: Date?
    /// Moved to the Trash, then emptied from it right after the clean ("Empty these from the Trash afterwards").
    /// Gone for good: it cannot be put back.
    public var emptiedFromTrash: Bool
    /// Why emptying this item from the Trash failed or was refused. The item stays trashed.
    public var emptyError: String?
    /// Folder or file, for " (<n> folders)", " (<n> files)" or " (<n> items)". Nil in history written before it was
    /// stored (shown as a folder, as before).
    public var kind: MatchItemKind?

    public init(id: UUID = UUID(), ruleId: String, ruleName: String, path: String, allocatedSize: Int64, method: HistoryMethod,
                outcome: ItemOutcome, trashPath: String? = nil, regenerate: String? = nil, command: String? = nil,
                restoredAt: Date? = nil, emptiedFromTrash: Bool = false, emptyError: String? = nil,
                kind: MatchItemKind? = nil) {
        self.id = id
        self.ruleId = ruleId
        self.ruleName = ruleName
        self.path = path
        self.allocatedSize = allocatedSize
        self.method = method
        self.outcome = outcome
        self.trashPath = trashPath
        self.regenerate = regenerate
        self.command = command
        self.restoredAt = restoredAt
        self.emptiedFromTrash = emptiedFromTrash
        self.emptyError = emptyError
        self.kind = kind
    }

    private enum CodingKeys: String, CodingKey {
        case id, ruleId, ruleName, path, allocatedSize, method, outcome, trashPath, regenerate, command, restoredAt
        case emptiedFromTrash, emptyError, kind
    }

    /// History written before emptiedFromTrash and emptyError existed still decodes: they default to false and nil.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        ruleId = try c.decode(String.self, forKey: .ruleId)
        ruleName = try c.decode(String.self, forKey: .ruleName)
        path = try c.decode(String.self, forKey: .path)
        allocatedSize = try c.decode(Int64.self, forKey: .allocatedSize)
        method = try c.decode(HistoryMethod.self, forKey: .method)
        outcome = try c.decode(ItemOutcome.self, forKey: .outcome)
        trashPath = try c.decodeIfPresent(String.self, forKey: .trashPath)
        regenerate = try c.decodeIfPresent(String.self, forKey: .regenerate)
        command = try c.decodeIfPresent(String.self, forKey: .command)
        restoredAt = try c.decodeIfPresent(Date.self, forKey: .restoredAt)
        emptiedFromTrash = try c.decodeIfPresent(Bool.self, forKey: .emptiedFromTrash) ?? false
        emptyError = try c.decodeIfPresent(String.self, forKey: .emptyError)
        kind = try c.decodeIfPresent(MatchItemKind.self, forKey: .kind)
    }

    /// From one item of a run.
    public init(_ report: ItemReport) {
        let item = report.item
        var method: HistoryMethod
        var command: String?
        switch item.method {
        case .trash: method = .trash
        case .delete: method = .delete
        case .command(_, let executable, let arguments):
            method = .command
            command = ([executable] + arguments).joined(separator: " ")
        case .adminOnly:
            method = .trash  // its Terminal command moves the item to the Trash
        case .skipped:
            // Never planned: the rule's first removing step says what it would have been.
            method = item.selected.rule.action.steps.lazy.compactMap { step -> HistoryMethod? in
                switch step {
                case .command: .command
                case .trash: .trash
                case .delete: .delete
                case .none: nil
                }
            }.first ?? .trash
        }
        var trashPath: String?
        if case .trashed(let path) = report.outcome { trashPath = path }
        self.init(ruleId: item.ruleId, ruleName: item.ruleName, path: item.path, allocatedSize: item.allocatedSize,
                  method: method, outcome: report.outcome, trashPath: trashPath, regenerate: item.regenerate, command: command,
                  kind: item.selected.result.kind)
    }

    /// Trashed, still in the Trash (not emptied, not partly removed) and not put back yet.
    public var canPutBack: Bool {
        guard case .trashed = outcome, restoredAt == nil, !emptiedFromTrash, let trashPath else { return false }
        return !(trashPath as NSString).lastPathComponent.hasPrefix(LiveFileOperations.deletingPrefix)
    }

    /// Applies what emptying the Trash did to this item.
    mutating func apply(_ emptying: TrashEmptying) {
        switch emptying {
        case .emptied:
            emptiedFromTrash = true
        case .failed(let message, let leftAt):
            emptyError = message
            if let leftAt { trashPath = leftAt }
        }
    }
}

public enum GapReason: String, Sendable, Codable, Equatable {
    case inTrash
    case snapshots
    case sharedOrChanged
    /// The free space after the clean could not be read, so there is no measured gain.
    case capacityUnreadable
}

public struct GainExplanation: Sendable, Codable, Equatable {
    public var reason: GapReason
    public var bytes: Int64?
    public var plainText: String

    public init(reason: GapReason, bytes: Int64?, plainText: String) {
        self.reason = reason
        self.bytes = bytes
        self.plainText = plainText
    }
}

public struct HistoryEntry: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var startedAt: Date
    public var finishedAt: Date
    public var cancelled: Bool
    public var capacityBefore: VolumeCapacity
    public var capacityAfter: VolumeCapacity
    /// capacityAfter.availableBytes − capacityBefore.availableBytes: really free space, never purgeable. May be negative.
    public var measuredGainBytes: Int64
    /// CleanRunReport.removedBytesEstimate.
    public var estimatedBytes: Int64
    /// Every item of the run, skipped and failed ones included, then the items skipped before the run.
    public var items: [HistoryItem]
    public var explanations: [GainExplanation]
    /// Free space as Finder shows it (volumeAvailableCapacityForImportantUsageKey) before and after the run, for
    /// display only; gains use `measuredGainBytes`. Nil in entries written before these were stored, and after when
    /// it could not be read.
    public var finderFreeBefore: Int64?
    public var finderFreeAfter: Int64?

    public init(id: UUID = UUID(), startedAt: Date, finishedAt: Date, cancelled: Bool, capacityBefore: VolumeCapacity,
                capacityAfter: VolumeCapacity, measuredGainBytes: Int64, estimatedBytes: Int64, items: [HistoryItem],
                explanations: [GainExplanation], finderFreeBefore: Int64? = nil, finderFreeAfter: Int64? = nil) {
        self.id = id
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.cancelled = cancelled
        self.capacityBefore = capacityBefore
        self.capacityAfter = capacityAfter
        self.measuredGainBytes = measuredGainBytes
        self.estimatedBytes = estimatedBytes
        self.items = items
        self.explanations = explanations
        self.finderFreeBefore = finderFreeBefore
        self.finderFreeAfter = finderFreeAfter
    }

    public static let capacityUnreadableText = "Free space could not be read after the clean"

    /// Builds the entry of a finished run. `capacityAfter` nil means it could not be read: the before value is used,
    /// the measured gain is 0 and the explanation says so.
    /// `emptying` says, by trash path, what emptying the Trash afterwards did; emptied items count as freed at once.
    public init(report: CleanRunReport, capacityBefore: VolumeCapacity, capacityAfter: VolumeCapacity?, snapshotCount: Int,
                emptying: [String: TrashEmptying] = [:]) {
        let items = (report.steps.flatMap(\.items) + report.skippedBeforeRun).map { itemReport -> HistoryItem in
            var item = HistoryItem(itemReport)
            if case .trashed(let trashPath) = itemReport.outcome, let result = emptying[trashPath] { item.apply(result) }
            return item
        }
        let after = capacityAfter ?? capacityBefore
        let measured = after.availableBytes - capacityBefore.availableBytes

        func bytes(_ matches: (HistoryItem) -> Bool) -> Int64 {
            items.filter(matches).reduce(0) { $0 + $1.allocatedSize }
        }
        func isTrashed(_ item: HistoryItem) -> Bool { if case .trashed = item.outcome { true } else { false } }
        // Only what is still in the Trash; emptied items freed their space during the clean.
        let trashed = bytes { isTrashed($0) && !$0.emptiedFromTrash }
        let immediate = bytes { $0.outcome == .deleted || $0.outcome == .commandSucceeded || (isTrashed($0) && $0.emptiedFromTrash) }

        var explanations: [GainExplanation] = []
        if trashed > 0 {
            explanations.append(GainExplanation(
                reason: .inTrash, bytes: trashed,
                plainText: "\(Self.gigabytes(trashed)) went to the Trash. It frees up when you empty the Trash."))
        }
        if snapshotCount > 0 {
            explanations.append(GainExplanation(
                reason: .snapshots, bytes: nil,
                plainText: "Time Machine snapshots can still hold deleted files until macOS removes them."))
        }
        if capacityAfter == nil {
            explanations.append(GainExplanation(reason: .capacityUnreadable, bytes: nil, plainText: Self.capacityUnreadableText))
        } else if immediate > 0 && measured < immediate / 2 {
            explanations.append(GainExplanation(
                reason: .sharedOrChanged, bytes: immediate - max(0, measured),
                plainText: "Some files shared space with copies, or apps wrote new data during the clean."))
        }

        var before = capacityBefore, afterRounded = after
        before.readAt = Self.storable(before.readAt)
        afterRounded.readAt = Self.storable(afterRounded.readAt)
        self.init(startedAt: Self.storable(report.startedAt), finishedAt: Self.storable(report.finishedAt),
                  cancelled: report.cancelled, capacityBefore: before, capacityAfter: afterRounded, measuredGainBytes: measured,
                  estimatedBytes: report.removedBytesEstimate, items: items, explanations: explanations,
                  finderFreeBefore: capacityBefore.availableForImportantUsageBytes,
                  finderFreeAfter: capacityAfter?.availableForImportantUsageBytes)
    }

    /// Rounded to whole milliseconds, the precision of the dates in history.json, so an entry equals itself after
    /// it was saved and loaded.
    public static func storable(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    /// One decimal, 1 GB = 1,000,000,000 bytes.
    public static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_000_000_000)
    }
}

/// What emptying one trashed item from the Trash did.
public enum TrashEmptying: Sendable, Equatable {
    case emptied
    /// Refused or failed. `leftAt` is where a partly removed item now is, when it moved.
    case failed(String, leftAt: String?)
}
