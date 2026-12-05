// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Observation
import UnunuActions
import UnunuScan

/// The state of Large files: the search, the two views, the one selected row and Move to Trash.
///
/// The only place Ununu looks at personal files. It searches only when the user opens the screen: the first time in
/// an app session, again when the last result is older than 10 minutes, or after a clean. Leaving the screen cancels
/// a running search. Nothing is ever selected for the user, and nothing is removed in bulk: Move to Trash acts on the
/// one row the user picked, through LargeFileTrash.
@MainActor
@Observable
final class LargeFilesController {
    enum Phase: Equatable {
        case idle
        case searching
        case done
        case failed(String)
    }

    /// A result older than this is searched again on open.
    fileprivate static let staleAfter: TimeInterval = 600

    private(set) var phase: Phase = .idle
    /// What the last finished search found, minus what was moved to the Trash since.
    private(set) var files: [LargeFile] = [] {
        didSet { filesVersion &+= 1 }
    }
    /// Goes up by one each time `files` changes, so the shown list knows to be worked out again.
    private(set) var filesVersion = 0
    /// Files looked at so far (while searching) or in all (after).
    private(set) var filesLookedAt = 0
    private(set) var finishedAt: Date?
    /// Full Disk Access was missing during the search, so some folders could not be read.
    private(set) var incomplete = false
    var view: LargeFilesView = .large
    /// At most one row; nothing is ever selected for the user.
    private(set) var selectedPath: String?
    /// Why Move to Trash did not work, by path; the row stays.
    private(set) var errors: [String: String] = [:]
    /// Rows whose Move to Trash is running.
    private(set) var moving: Set<String> = []

    @ObservationIgnored private(set) var staleAfterClean = false
    /// Every path the finder returned in this app session: Move to Trash refuses anything else.
    @ObservationIgnored private(set) var knownPaths: Set<String> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let makeFinder: @Sendable (_ excludedPaths: Set<String>) -> LargeFileFinder
    @ObservationIgnored private let mover: LargeFileTrash
    @ObservationIgnored private let hasFullDiskAccess: @Sendable () async -> Bool
    /// After a file went to the Trash (AppModel reads free space again).
    @ObservationIgnored var onMoved: (() -> Void)?

    init(makeFinder: @escaping @Sendable (Set<String>) -> LargeFileFinder = { LargeFileFinder(excludedPaths: $0) },
         mover: LargeFileTrash = LargeFileTrash(),
         hasFullDiskAccess: @escaping @Sendable () async -> Bool = {
             await Task.detached(priority: .userInitiated) { FullDiskAccess.status() == .granted }.value
         }) {
        self.makeFinder = makeFinder
        self.mover = mover
        self.hasFullDiskAccess = hasFullDiskAccess
    }

    var isSearching: Bool { phase == .searching }

    func needsSearch(now: Date) -> Bool {
        guard let finishedAt else { return true }
        return staleAfterClean || now.timeIntervalSince(finishedAt) > Self.staleAfter
    }

    /// The screen appeared. `excludedPaths`: the current rule matches, which belong to Cleanable.
    func appear(excludedPaths: Set<String>, now: Date = Date()) {
        guard !isSearching, needsSearch(now: now) else { return }
        search(excludedPaths: excludedPaths)
    }

    /// The screen went away: a running search stops. The last finished result stays. Returns the stopped search,
    /// which ends soon after and whose result is ignored.
    @discardableResult
    func disappear() -> Task<Void, Never>? {
        guard isSearching else { return nil }
        generation += 1
        let stopped = task
        task?.cancel()
        task = nil
        phase = finishedAt == nil ? .idle : .done
        return stopped
    }

    /// The disk changed: the next open searches again.
    func markStale() {
        staleAfterClean = true
    }

    func search(excludedPaths: Set<String>) {
        task?.cancel()
        generation += 1
        let current = generation
        phase = .searching
        filesLookedAt = 0
        selectedPath = nil
        errors = [:]
        let finder = makeFinder(excludedPaths)
        let fullDiskAccess = hasFullDiskAccess
        let report: @Sendable (Int) -> Void = { [weak self] count in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.filesLookedAt = count
            }
        }
        task = Task { [weak self] in
            let granted = await fullDiskAccess()
            let worker = Task.detached(priority: .userInitiated) { try await finder.find(progress: report) }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            self?.finish(result, granted: granted, generation: current)
        }
    }

    private func finish(_ result: Result<LargeFileSearch, any Error>, granted: Bool, generation finished: Int) {
        guard finished == generation else { return }
        task = nil
        switch result {
        case .success(let search):
            files = search.files
            knownPaths.formUnion(search.files.map(\.path))
            filesLookedAt = search.filesLookedAt
            finishedAt = Date()
            staleAfterClean = false
            incomplete = !granted
            phase = .done
        case .failure(is CancellationError):
            phase = finishedAt == nil ? .idle : .done
        case .failure(let error):
            phase = .failed(String(describing: error))
        }
    }

    // MARK: Selection

    /// Click: selects the row, or clears it when it was selected.
    func toggleSelection(_ path: String) {
        selectedPath = selectedPath == path ? nil : path
    }

    /// Return on the focused row: selects it.
    func select(_ path: String) {
        selectedPath = path
    }

    /// Escape.
    func clearSelection() {
        selectedPath = nil
    }

    // MARK: Move to Trash

    /// Moves the one file to the Trash through LargeFileTrash (checks, move, measured gain, history). On success the
    /// row goes; on failure the reason shows under it and the row stays.
    func moveToTrash(_ file: LargeFile) async {
        guard !moving.contains(file.path) else { return }
        moving.insert(file.path)
        errors[file.path] = nil
        let mover = self.mover, known = knownPaths
        let result = await Task.detached(priority: .userInitiated) {
            await mover.moveToTrash(file, knownPaths: known)
        }.value
        moving.remove(file.path)
        switch result {
        case .success:
            files.removeAll { $0.path == file.path }
            knownPaths.remove(file.path)
            if selectedPath == file.path { selectedPath = nil }
            onMoved?()
        case .failure(let refusal):
            errors[file.path] = refusal.description
        }
    }
}
