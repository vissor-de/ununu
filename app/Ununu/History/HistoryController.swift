// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Observation
import UnunuActions

/// The state of History: the entries from history.json, the selected run and Put back. Put back goes through
/// HistoryStore.putBack, which never overwrites anything.
@MainActor
@Observable
final class HistoryController {
    /// Newest first.
    private(set) var entries: [HistoryEntry] = []
    private(set) var loaded = false
    private(set) var selectedId: UUID?
    /// Put back failures in plain words, by item row id; cleared when the selection changes.
    private(set) var errors: [String: [String]] = [:]
    /// Rows whose Put back is running.
    private(set) var puttingBack: Set<String> = []
    /// Where an unreadable history.json was kept; History shows a notice about it until the next clean.
    private(set) var unreadableFile: String?

    @ObservationIgnored let store: HistoryStore
    /// The entry to select on the next load (Done's Show history).
    @ObservationIgnored private var pendingSelection: UUID?
    /// After something went back: AppModel marks the scan and Large files stale.
    @ObservationIgnored var onPutBack: (() -> Void)?

    fileprivate static let unreadableKey = "history.unreadableFile"
    @ObservationIgnored private let defaults: UserDefaults

    init(store: HistoryStore = .standard, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        unreadableFile = defaults.string(forKey: Self.unreadableKey)
        checkHasHistory()
    }

    /// Whether history.json or a set-aside unreadable file exists (Settings > General "Clear history").
    private(set) var hasHistory = false

    /// Checks the folder for history files; cheap, a directory listing.
    func checkHasHistory() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: store.directory.path)) ?? []
        hasHistory = names.contains(where: HistoryStore.isHistoryFile)
    }

    /// Settings > General "Clear history": deletes history.json and the unreadable files. Items in the Trash stay;
    /// History shows its empty state. Returns false when a file could not be removed.
    @discardableResult
    func clearAll() async -> Bool {
        let store = self.store
        let ok = await Task.detached(priority: .userInitiated) { (try? store.clear()) != nil }.value
        entries = []
        selectedId = nil
        errors = [:]
        loaded = true
        clearUnreadableNotice()
        checkHasHistory()
        return ok
    }

    /// The History notice, while an unreadable file was set aside since the last clean.
    var notice: Notice? { unreadableFile.map { .historyUnreadable(file: $0) } }

    /// A clean finished: the notice has done its job.
    func clearUnreadableNotice() {
        unreadableFile = nil
        defaults.removeObject(forKey: Self.unreadableKey)
    }

    private func noteSetAside(_ url: URL?) {
        guard let url else { return }
        unreadableFile = url.path
        defaults.set(url.path, forKey: Self.unreadableKey)
    }

    var selected: HistoryEntry? {
        entries.first { $0.id == selectedId } ?? entries.first
    }

    /// Reads history.json again. Selects the pending entry when there is one, else keeps the selection if it still
    /// exists, else the newest.
    func load() async {
        let store = self.store
        let read = await Task.detached(priority: .userInitiated) { store.loadChecked() }.value
        noteSetAside(read.setAside)
        apply(read.entries)
        checkHasHistory()
    }

    func apply(_ read: [HistoryEntry]) {
        entries = read
        loaded = true
        if let pending = pendingSelection, read.contains(where: { $0.id == pending }) {
            select(pending)
        } else if selectedId == nil || !read.contains(where: { $0.id == selectedId }) {
            selectedId = read.first?.id
            errors = [:]
        }
        pendingSelection = nil
    }

    /// The screen opens: the newest entry, or the one asked for.
    func open(selecting id: UUID? = nil) {
        pendingSelection = id
        selectedId = nil
    }

    func select(_ id: UUID) {
        guard selectedId != id else { return }
        selectedId = id
        errors = [:]
    }

    /// Puts back every item of the row that is still in the Trash. A failure leaves that item in the Trash and is
    /// shown under the row; the others still go back. The total freed does not change: it is history.
    func putBack(_ row: HistoryItemRow, in entry: HistoryEntry) async {
        guard !puttingBack.contains(row.id), !row.putBackIds.isEmpty else { return }
        puttingBack.insert(row.id)
        errors[row.id] = nil
        let store = self.store, entryId = entry.id, ids = row.putBackIds
        let items = Dictionary(entry.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let (messages, movedAny) = await Task.detached(priority: .userInitiated) { () -> ([String], Bool) in
            var messages: [String] = []
            var moved = false
            for id in ids {
                do {
                    _ = try store.putBack(itemId: id, in: entryId)
                    moved = true
                } catch {
                    messages.append(HistoryModel.putBackMessage(error, item: items[id]))
                }
            }
            return (messages, moved)
        }.value
        puttingBack.remove(row.id)
        if !messages.isEmpty { errors[row.id] = messages }
        await reload()
        if movedAny { onPutBack?() }
    }

    private func reload() async {
        let keep = selectedId
        let store = self.store
        let read = await Task.detached(priority: .userInitiated) { store.loadChecked() }.value
        noteSetAside(read.setAside)
        entries = read.entries
        selectedId = keep
    }
}
