// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation
import UnunuActions
import UnunuRules
import UnunuScan

/// One row of the right column: the items of one rule in one run that share a state, aggregated.
struct HistoryItemRow: Identifiable, Equatable {
    enum Icon: Equatable {
        case category(RuleCategory)
        case largeFile(IconName)
        case unknown
    }

    let id: String
    let ruleId: String
    /// The rule name, plus " (<n> folders)", " (<n> files)" or " (<n> items)" when there are several; for a Large
    /// file, the file's name.
    let name: String
    let icon: Icon
    let bytes: Int64
    let state: HistoryModel.ItemState
    /// Every item of the row.
    let itemIds: [UUID]
    /// The items Put back moves: still in the Trash and not put back yet.
    let putBackIds: [UUID]

    /// Failed, skipped or cancelled: name, sub line and size in text2 (text3 is only for non-text elements).
    var notCleaned: Bool {
        if case .notCleaned = state { true } else { false }
    }

    var canPutBack: Bool { !putBackIds.isEmpty }
}

/// Pure logic of History (design/source/History.html): totals, date texts, the run rows and the item rows.
enum HistoryModel {
    static let emptyText = "No cleans yet. Everything Ununu removes will be listed here."

    // MARK: Left column

    /// The sum of measured gains over all entries; a negative gain counts as 0.
    static func totalFreed(_ entries: [HistoryEntry]) -> Int64 {
        entries.reduce(0) { $0 + max(0, $1.measuredGainBytes) }
    }

    /// "over 4 cleans since September", "over 4 cleans since September 2025" when the first clean is not in the
    /// current year, "in 1 clean on November 18" (with the year when not this year). Empty without entries.
    static func sinceText(_ entries: [HistoryEntry], now: Date, calendar: Calendar = .current) -> String {
        guard let first = entries.map(\.startedAt).min() else { return "" }
        let thisYear = calendar.isDate(first, equalTo: now, toGranularity: .year)
        if entries.count == 1 {
            return "in 1 clean on " + DateText.fixed(first, thisYear ? "MMMM d" : "MMMM d, yyyy", calendar: calendar)
        }
        return "over \(entries.count) cleans since " + DateText.fixed(first, thisYear ? "MMMM" : "MMMM yyyy", calendar: calendar)
    }

    /// "Today, 15:20", "Yesterday, 09:10", "November 18", "November 18, 2025".
    static func dateLine(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today, " + DateText.fixed(date, "HH:mm", calendar: calendar) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday, " + DateText.fixed(date, "HH:mm", calendar: calendar)
        }
        let thisYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return DateText.fixed(date, thisYear ? "MMMM d" : "MMMM d, yyyy", calendar: calendar)
    }

    /// A run made from Large files: every item is a Large file.
    static func isLargeFileEntry(_ entry: HistoryEntry) -> Bool {
        !entry.items.isEmpty && entry.items.allSatisfy { $0.ruleId == LargeFileTrash.ruleId }
    }

    /// "4 items", "1 item", "1 large file"; ", stopped" when the run was stopped.
    static func runSubLine(_ entry: HistoryEntry) -> String {
        let count = entry.items.filter { cleaned($0.outcome) }.count
        var text: String
        if isLargeFileEntry(entry) {
            text = "\(entry.items.count) \(entry.items.count == 1 ? "large file" : "large files")"
        } else {
            text = "\(count) \(count == 1 ? "item" : "items")"
        }
        if entry.cancelled { text += ", stopped" }
        return text
    }

    /// The gain shown for a run; a negative gain shows as 0.
    static func gain(_ entry: HistoryEntry) -> Int64 { max(0, entry.measuredGainBytes) }

    // MARK: Right column

    /// "Free space was 83.2 GB before and 111.6 GB after.", with the free space Finder shows, rounded down. Entries
    /// written before those figures were stored keep "Measured on your disk: 83.2 GB free before, 111.6 GB after."
    /// (really free space).
    static func measuredLine(_ entry: HistoryEntry) -> String {
        if let before = entry.finderFreeBefore, let after = entry.finderFreeAfter {
            return "Free space was \(EdgeStates.freeText(before)) before and \(EdgeStates.freeText(after)) after."
        }
        return "Measured on your disk: \(ByteSize(entry.capacityBefore.availableBytes).text) free before, "
            + "\(ByteSize(entry.capacityAfter.availableBytes).text) after."
    }

    enum ItemState: Equatable {
        /// The tool's name, such as "npm".
        case command(tool: String)
        case deleted(regenerate: String?)
        case inTrash
        case emptiedByUnunu
        case emptiedFromTrash
        case putBack(Date)
        case notCleaned(reason: String)
    }

    static let cancelledReason = "Not cleaned, the clean was stopped first"

    /// One item's state. `trashExists` checks a Trash path now (lstat).
    static func state(_ item: HistoryItem, trashExists: (String) -> Bool) -> ItemState {
        switch item.outcome {
        case .commandSucceeded:
            let executable = item.command?.split(separator: " ").first.map(String.init) ?? item.ruleName
            return .command(tool: (executable as NSString).lastPathComponent)
        case .deleted:
            return .deleted(regenerate: item.regenerate)
        case .trashed:
            if let restored = item.restoredAt { return .putBack(restored) }
            if item.emptiedFromTrash { return .emptiedByUnunu }
            if let trashPath = item.trashPath, trashExists(trashPath) { return .inTrash }
            return .emptiedFromTrash
        case .failed(let reason), .skipped(let reason):
            return .notCleaned(reason: reason)
        case .cancelled:
            return .notCleaned(reason: cancelledReason)
        }
    }

    static func subLine(_ state: ItemState, now: Date, calendar: Calendar = .current) -> String {
        switch state {
        case .command(let tool): "Cleaned by \(tool)"
        case .deleted(let regenerate?) where !regenerate.isEmpty: "Removed directly. To get it back: \(regenerate)"
        case .deleted: "Removed directly"
        case .inTrash: "In the Trash"
        case .emptiedByUnunu: "Moved to the Trash and emptied"
        case .emptiedFromTrash: "Emptied from the Trash"
        case .putBack(let date): "Put back " + DateText.moment(date, now: now, calendar: calendar)
        case .notCleaned(let reason): reason
        }
    }

    /// The item rows of a run: one per rule for what was cleaned, largest first, then one per rule and reason for
    /// what was not. A row's state is the first of: put back, in the Trash, emptied by Ununu, emptied from the Trash,
    /// cleaned by a tool, removed directly.
    static func rows(_ entry: HistoryEntry, categories: [String: RuleCategory],
                     trashExists: (String) -> Bool = HistoryModel.exists) -> [HistoryItemRow] {
        struct Group {
            var key: String
            var items: [(HistoryItem, ItemState)]
        }
        var groups: [Group] = []
        var index: [String: Int] = [:]
        for item in entry.items {
            let state = state(item, trashExists: trashExists)
            var key = item.ruleId + "|cleaned"
            if case .notCleaned(let reason) = state { key = item.ruleId + "|not|" + reason }
            // Each Large file is its own row.
            if item.ruleId == LargeFileTrash.ruleId { key += "|" + item.id.uuidString }
            if let at = index[key] {
                groups[at].items.append((item, state))
            } else {
                index[key] = groups.count
                groups.append(Group(key: key, items: [(item, state)]))
            }
        }

        let rows = groups.map { group -> HistoryItemRow in
            let items = group.items.map(\.0), states = group.items.map(\.1)
            let first = items[0]
            let isLarge = first.ruleId == LargeFileTrash.ruleId
            var name = isLarge ? (first.path as NSString).lastPathComponent : first.ruleName
            name += CountedItems.suffix(items.map(\.kind))
            let icon: HistoryItemRow.Icon
            if isLarge {
                let file = LargeFile(path: first.path, name: (first.path as NSString).lastPathComponent,
                                     allocatedSize: first.allocatedSize, lastUse: nil, contentType: nil)
                icon = .largeFile(LargeFilesModel.icon(for: file))
            } else if let category = categories[first.ruleId] {
                icon = .category(category)
            } else {
                icon = .unknown
            }
            return HistoryItemRow(
                id: group.key, ruleId: first.ruleId, name: name, icon: icon,
                bytes: items.reduce(0) { $0 + $1.allocatedSize }, state: rowState(states), itemIds: items.map(\.id),
                putBackIds: zip(items, states).filter { $1 == .inTrash && $0.canPutBack }.map(\.0.id))
        }
        let cleanedRows = rows.filter { !$0.notCleaned }.sorted { $0.bytes > $1.bytes }
        let notCleanedRows = rows.filter(\.notCleaned).sorted { $0.bytes > $1.bytes }
        return cleanedRows + notCleanedRows
    }

    fileprivate static func rowState(_ states: [ItemState]) -> ItemState {
        let restored = states.compactMap { state -> Date? in if case .putBack(let date) = state { date } else { nil } }
        if let latest = restored.max() { return .putBack(latest) }
        for wanted in [ItemState.inTrash, .emptiedByUnunu, .emptiedFromTrash] where states.contains(wanted) { return wanted }
        if let command = states.first(where: { if case .command = $0 { true } else { false } }) { return command }
        return states[0]
    }

    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    // MARK: Put back

    /// A Put back failure in plain words, such as "Something new is already at ~/Library/Caches/x, so it was left in
    /// the Trash."
    static func putBackMessage(_ error: any Error, item: HistoryItem?, home: String = PathDisplay.home) -> String {
        let path = item.map { PathDisplay.abbreviated($0.path, home: home) } ?? "its old place"
        let folder = item.map { PathDisplay.abbreviated(($0.path as NSString).deletingLastPathComponent, home: home) } ?? "its folder"
        switch error {
        case PutBackError.originalPathTaken: return "Something new is already at \(path), so it was left in the Trash."
        case PutBackError.originalFolderMissing: return "The folder \(folder) no longer exists, so it was left in the Trash."
        case PutBackError.missingFromTrash: return "\(path) is no longer in the Trash, so it could not be put back."
        case PutBackError.emptiedFromTrash: return "\(path) was emptied from the Trash, so it cannot come back."
        case PutBackError.alreadyRestored: return "\(path) was already put back."
        case PutBackError.notTrashed, PutBackError.notInHistory: return "\(path) is not in the Trash, so there is nothing to put back."
        case PutBackError.moveFailed(let reason): return "\(path) could not be moved back (\(reason)), so it was left in the Trash."
        case is HistoryStoreError: return "\(path) went back, but History could not be updated."
        default: return "\(path) could not be put back: \(error.localizedDescription)"
        }
    }

    // MARK: Helpers

    private static func cleaned(_ outcome: ItemOutcome) -> Bool {
        switch outcome {
        case .trashed, .deleted, .commandSucceeded: true
        case .failed, .skipped, .cancelled: false
        }
    }

}
