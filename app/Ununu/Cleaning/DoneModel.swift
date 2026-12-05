// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuActions

/// The Done screen, from the history entry of the run (nil when the session failed before it could write one).
struct DoneModel: Equatable, Sendable {
    /// The run's history entry, for Show history.
    var entryId: UUID?
    var cancelled: Bool
    /// The measured gain, never below 0.
    var freedBytes: Int64
    var freeBefore: Int64
    var freeNow: Int64
    var totalBytes: Int64
    /// The error first (when the session failed), then each explanation.
    var lines: [String]
    var steps: [CleanStepRow]
    /// The bottom bar's left text: one rule's regenerate hint, a general line for several, or empty.
    var hint: String

    /// The bottom bar with one rule's regenerate hint: "To get it back: npm install".
    static func oneHint(_ hint: String) -> String { "To get it back: \(hint)" }

    static let nothingFreed = "Nothing was freed. See History for each item."
    static let severalHints = "Some folders come back when you use them again. History shows how."

    /// `fallbackFree` and `fallbackTotal` are used when there is no entry (the free space before, from Review).
    init(entry: HistoryEntry?, failure: String?, cleaning: CleaningModel, fallbackFree: Int64, fallbackTotal: Int64) {
        entryId = entry?.id
        cancelled = entry?.cancelled ?? cleaning.stopRequested
        if let entry {
            // Free space as macOS Settings and the sidebar show it; the freed number is the measured gain.
            freeBefore = entry.finderFreeBefore ?? entry.capacityBefore.availableForImportantUsageBytes
            freeNow = entry.finderFreeAfter ?? entry.capacityAfter.availableForImportantUsageBytes
            totalBytes = entry.capacityBefore.totalBytes
            freedBytes = max(0, entry.measuredGainBytes)
        } else {
            freeBefore = fallbackFree
            freeNow = fallbackFree
            totalBytes = fallbackTotal
            freedBytes = 0
        }

        var lines = [failure].compactMap { $0 } + (entry?.explanations.map(\.plainText) ?? [])
        if lines.isEmpty && (entry?.measuredGainBytes ?? 0) <= 0 { lines = [Self.nothingFreed] }
        self.lines = lines

        let emptied = Set(entry?.items.filter(\.emptiedFromTrash).map(\.path) ?? [])
        steps = cleaning.steps.map { row in
            var row = row
            row.emptied = emptied
            if row.status == .waiting || row.status == .running { row.settle() }
            return row
        }

        var hints: [String: String] = [:]
        for row in steps {
            for item in row.step.items where CleanStepRow.succeeded(row.outcomes[item.path]) {
                if let hint = item.regenerate, !hint.isEmpty { hints[item.ruleId] = hint }
            }
        }
        hint = switch hints.count {
        case 0: ""
        case 1: hints.values.first.map(Self.oneHint) ?? ""
        default: Self.severalHints
        }
    }

    var title: String { cancelled ? "Stopped" : "Done" }

    static let segments = 40

    /// Free before: used, then free.
    var beforeSegments: [ReviewModel.Segment] {
        let used = fraction(totalBytes - freeBefore)
        return (0..<Self.segments).map { Double($0) / Double(Self.segments) < used ? .used : .free }
    }

    /// Free now: used, what this clean freed in lavender, then free.
    var nowSegments: [ReviewModel.Segment] {
        let usedBefore = fraction(totalBytes - freeBefore)
        let usedNow = fraction(totalBytes - freeNow)
        return (0..<Self.segments).map { index in
            let f = Double(index) / Double(Self.segments)
            return f < usedNow ? .used : f < usedBefore ? .cleanable : .free
        }
    }

    private func fraction(_ bytes: Int64) -> Double {
        totalBytes > 0 ? min(1, max(0, Double(bytes) / Double(totalBytes))) : 0
    }
}
