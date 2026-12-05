// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// When results are stale, and what each screen refreshes on its next visit. No I/O: AppModel feeds it events and acts
/// on what `visit` returns.
///
/// - A Scanning setting changed, or the rules were updated: Overview, Cleanable and the Space map scan again, and
///   Overview says "Settings changed" until that scan starts. Large files searches again.
/// - A clean finished, a Put back, or Full Disk Access was granted: the disk changed, so the same, without
///   "Settings changed".
/// - A Large files Move to Trash: nothing goes stale. The list updates in place and the file is still in the Trash,
///   so no size the scan shows has changed; only free space is read again (FreeSpaceMonitor).
/// - Any scan that starts clears the scan mark and "Settings changed".
struct StaleTracker: Equatable, Sendable {
    enum Screen: CaseIterable, Sendable { case overview, cleanable, spaceMap, largeFiles, history }
    enum Refresh: Equatable, Sendable {
        /// A new disk scan and rule match.
        case rescan
        /// Large files searches the home folder again when it opens.
        case searchAgain
    }

    private(set) var scanStale = false
    private(set) var largeFilesStale = false
    /// The mark came from Settings or a rule update: Overview's status says "Settings changed".
    private(set) var settingsChanged = false

    // MARK: Inputs

    mutating func settingsDidChange() {
        scanStale = true
        largeFilesStale = true
        settingsChanged = true
    }

    mutating func rulesUpdated() {
        settingsDidChange()
    }

    mutating func cleanFinished() { diskChanged() }

    mutating func putBack() { diskChanged() }

    mutating func accessGranted() { diskChanged() }

    mutating func largeFileTrashed() {}

    mutating func scanStarted() {
        scanStale = false
        settingsChanged = false
    }

    private mutating func diskChanged() {
        scanStale = true
        largeFilesStale = true
    }

    // MARK: Outputs

    /// What `screen` would refresh if visited now.
    func refresh(on screen: Screen) -> Refresh? {
        switch screen {
        case .overview, .cleanable, .spaceMap: scanStale ? .rescan : nil
        case .largeFiles: largeFilesStale ? .searchAgain : nil
        case .history: nil
        }
    }

    /// A visit to `screen`: what to refresh. Large files' mark is used up by the visit; the scan mark stays until the
    /// scan starts (`scanStarted`), so a scan that cannot start yet runs on a later visit.
    mutating func visit(_ screen: Screen) -> Refresh? {
        let refresh = refresh(on: screen)
        if refresh == .searchAgain { largeFilesStale = false }
        return refresh
    }
}
