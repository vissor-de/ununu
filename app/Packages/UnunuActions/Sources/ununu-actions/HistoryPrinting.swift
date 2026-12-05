// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuActions

func printHistory(_ store: HistoryStore) -> Int32 {
    let entries = store.load()
    print("History: \(store.fileURL.path)")
    print("Entries: \(entries.count)")
    for entry in entries {
        print("")
        describe(entry).forEach { print($0) }
    }
    return 0
}

/// The lines for one entry: date, measured gain, estimate, explanations, items by outcome, put-back candidates.
func describe(_ entry: HistoryEntry, shortenPath: (String) -> String = { $0 }) -> [String] {
    let dates = ISO8601DateFormatter()
    let gb = HistoryEntry.gigabytes
    var lines = [
        "Entry \(entry.id.uuidString)",
        "  date:          \(dates.string(from: entry.startedAt)) to \(dates.string(from: entry.finishedAt))\(entry.cancelled ? " (cancelled)" : "")",
        "  free before:   \(entry.capacityBefore.availableBytes) bytes on \(entry.capacityBefore.mountPoint)",
        "  free after:    \(entry.capacityAfter.availableBytes) bytes",
        "  measured gain: \(gb(entry.measuredGainBytes)) (\(entry.measuredGainBytes) bytes)",
        "  estimate:      up to \(gb(entry.estimatedBytes)) (\(entry.estimatedBytes) bytes)",
    ]
    lines.append("  explanations:  \(entry.explanations.isEmpty ? "none" : "")")
    for explanation in entry.explanations { lines.append("    - [\(explanation.reason.rawValue)] \(explanation.plainText)") }

    var counts: [String: Int] = [:]
    for item in entry.items { counts[outcomeName(item.outcome), default: 0] += 1 }
    lines.append("  items:         \(entry.items.count): " + counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    for item in entry.items {
        var line = "    - \(item.method.rawValue)  \(outcomeName(item.outcome))  \(item.allocatedSize) bytes  \(shortenPath(item.path))"
        if let trashPath = item.trashPath { line += "  -> \(shortenPath(trashPath))" }
        if let command = item.command { line += "  [\(shortenPath(command))]" }
        if let regenerate = item.regenerate, item.method == .delete { line += "  (get it back: \(regenerate))" }
        if let restored = item.restoredAt { line += "  put back \(dates.string(from: restored))" }
        if case .failed(let message) = item.outcome { line += "  (\(shortenPath(message)))" }
        if case .skipped(let reason) = item.outcome { line += "  (\(reason))" }
        lines.append(line)
    }
    let candidates = entry.items.filter(\.canPutBack)
    lines.append("  put back candidates: \(candidates.count)")
    for item in candidates { lines.append("    - \(item.id.uuidString)  \(shortenPath(item.path))") }
    return lines
}

private func outcomeName(_ outcome: ItemOutcome) -> String {
    switch outcome {
    case .trashed: "trashed"
    case .deleted: "deleted"
    case .commandSucceeded: "command succeeded"
    case .failed: "failed"
    case .skipped: "skipped"
    case .cancelled: "cancelled"
    }
}
