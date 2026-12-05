// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules
import UnunuScan

/// The one banner a screen can show under its header (docs/05 "Empty, edge and error states").
enum Notice: Equatable, Sendable {
    /// The disk scan could not finish; the cached scan from `lastScan` is shown.
    case scanFailed(lastScan: Date)
    /// Full Disk Access is off: some folders are not counted.
    case noFullDiskAccess
    /// Free space is under 5 GB or under 2% of the disk.
    case almostFull(freeBytes: Int64)
    /// history.json could not be read and was kept as `file`.
    case historyUnreadable(file: String)

    var icon: IconName {
        switch self {
        case .scanFailed, .historyUnreadable: .alertCircle
        case .noFullDiskAccess: .lock
        case .almostFull: .alertTriangle
        }
    }

    func text(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch self {
        case .scanFailed(let lastScan):
            "The last scan could not finish. Showing the scan from "
                + DateText.moment(lastScan, now: now, calendar: calendar, locale: locale) + "."
        case .noFullDiskAccess:
            "Ununu cannot see every folder, so sizes may be lower than they really are."
        case .almostFull(let free):
            "Only \(EdgeStates.freeText(free)) free. macOS needs some room to work well."
        case .historyUnreadable:
            "Older history could not be read. It was kept as a file in Ununu's folder."
        }
    }

    var actionTitle: String {
        switch self {
        case .scanFailed: "Try again"
        case .noFullDiskAccess: "Allow Full Disk Access"
        case .almostFull: "See what can go"
        case .historyUnreadable: "Show in Finder"
        }
    }
}

/// Pure decisions behind the empty, edge and error states. No I/O.
enum EdgeStates {
    enum Screen: Sendable { case overview, cleanable, spaceMap, largeFiles }

    /// Under 5 GB free, or under 2% of the disk, is almost full.
    fileprivate static let almostFullBytes: Int64 = 5_000_000_000
    fileprivate static let almostFullFraction = 0.02

    static func isAlmostFull(freeBytes: Int64, totalBytes: Int64) -> Bool {
        guard totalBytes > 0 else { return false }
        let free = max(0, freeBytes)
        return free < almostFullBytes || Double(free) < almostFullFraction * Double(totalBytes)
    }

    /// At most one notice per screen, in this order: scan failed, no Full Disk Access, almost full. The scan failed
    /// notice is for the screens that show the disk scan (Overview, Space map); almost full is Overview only.
    static func notice(for screen: Screen, scanFailedShowing lastScan: Date?, fullDiskAccess: FullDiskAccessStatus?,
                       freeBytes: Int64?, totalBytes: Int64?) -> Notice? {
        if let lastScan, screen == .overview || screen == .spaceMap { return .scanFailed(lastScan: lastScan) }
        if fullDiskAccess == .denied { return .noFullDiskAccess }
        if screen == .overview, let freeBytes, let totalBytes, isAlmostFull(freeBytes: freeBytes, totalBytes: totalBytes) {
            return .almostFull(freeBytes: freeBytes)
        }
        return nil
    }

    // MARK: Scan failed

    enum ScanFailure: Equatable, Sendable {
        /// Keep showing the cached scan from this date, with the notice.
        case showingCache(Date)
        /// No scan to show: a message state with the reason.
        case noCache(reason: String)
    }

    /// Nil when the scan did not fail.
    static func scanFailure(failed: Bool, technical: String?, cachedScanDate: Date?) -> ScanFailure? {
        guard failed else { return nil }
        if let cachedScanDate { return .showingCache(cachedScanDate) }
        return .noCache(reason: plainReason(technical))
    }

    static let scanFailedTitle = "The scan could not finish."
    static let scanFailedStatus = "Scan failed"

    /// The technical error in plain words; the error itself goes to the log only.
    static func plainReason(_ technical: String?) -> String {
        let text = technical ?? ""
        if text.contains("does not exist") || text.contains("is not a directory") {
            return "Your disk could not be found."
        }
        if text.contains("Could not read") || text.contains("not permitted") || text.contains("Permission") {
            return "Ununu was not allowed to read your disk."
        }
        return "Something stopped it before it was done."
    }

    // MARK: Nothing to clean ("Your Mac is tidy")

    static let tidyTitle = "Your Mac is tidy"
    /// Under the legend on Overview, in place of Review and clean.
    static let tidyHint = "Nothing to clean right now. Ununu checks again on every scan."
    static let inUseHeader = "In use right now"
    /// Cleanable's header and bottom bar when every row is in use or kept.
    static let nothingToCleanNow = "Nothing to clean right now"
    static let rescan = "Rescan"

    /// Finished, matched, and nothing ready to free.
    static func isNothingToClean(hasMatched: Bool, readyToFreeBytes: Int64, rulesFailed: Bool) -> Bool {
        hasMatched && !rulesFailed && readyToFreeBytes <= 0
    }

    /// The done dial without a cleanable part: used and free ticks only, the free space as the number. Used when the
    /// rules could not load.
    static func dialWithoutCleanable(usedFraction: Double, freeBytes: Int64, subtitle: String) -> DialModel {
        DialModel(state: .done, usedFraction: usedFraction, cleanableStart: usedFraction, cleanableFraction: 0,
                  scannedFraction: 1, bytes: Double(roundedDown(max(0, freeBytes))), subtitle: subtitle)
    }

    /// The tidy dial: used and free ticks only, no end dot, the green check, "Your Mac is tidy" and
    /// "<free> free on your disk" in place of the number.
    static func tidyDial(usedFraction: Double, freeBytes: Int64) -> DialModel {
        var dial = dialWithoutCleanable(usedFraction: usedFraction, freeBytes: freeBytes, subtitle: tidySubtitle(freeBytes))
        dial.tidy = true
        return dial
    }

    /// Overview: "83.2 GB free on your disk", no full stop (Overview.html).
    static func tidySubtitle(_ freeBytes: Int64) -> String { "\(freeText(freeBytes)) free on your disk" }

    /// Cleanable: "83.2 GB free on your disk."
    static func freeOnDiskLine(_ freeBytes: Int64) -> String { "\(tidySubtitle(freeBytes))." }

    /// Overview's category rows when tidy: the library's categories in their usual order, at most `limit`, each with
    /// the green check in place of a size. All categories when the library's are not known.
    static func tidyCategories(_ library: Set<RuleCategory>, limit: Int) -> [RuleCategory] {
        let known = library.isEmpty ? categoryOrder : categoryOrder.filter(library.contains)
        return Array(known.prefix(limit))
    }

    /// Cleanable rows whose every match is in use right now.
    static func inUseRows(_ rows: [RuleRow]) -> [RuleRow] {
        rows.filter { !$0.matches.isEmpty && $0.matches.allSatisfy(\.isInUse) }
    }

    /// Cleanable has nothing to select: no rows, or every row fully in use.
    static func cleanableIsEmpty(_ rows: [RuleRow]) -> Bool {
        rows.allSatisfy { !$0.matches.isEmpty && $0.matches.allSatisfy(\.isInUse) }
    }

    /// The order of the Overview list (Overview.html, tokens.json): Developer, Downloads, Apps, AI tools, Leftovers,
    /// Creative, then Browsers and System.
    static let categoryOrder: [RuleCategory] = [.developer, .downloads, .apps, .aiTools, .leftovers, .creative,
                                                .browsers, .system]

    // MARK: Rules

    static let rulesFailedStatus = "Rules could not load"
    static let rulesFailedTitle = "Ununu could not load its rules, so it cannot suggest anything to clean."
    static let rulesFailedLine = "Your disk sizes are still correct."
    static let rulesFailedSubtitle = "Free"
    fileprivate static let builtInRules = "Using the built-in rules"

    /// Settings > Rules notes the fallback only when an update was set aside and the built-in rules are in use.
    static func rulesNote(usingBuiltIn: Bool, updateSetAside: Bool) -> String? {
        usingBuiltIn && updateSetAside ? builtInRules : nil
    }

    // MARK: Done

    static let alreadyGone = "Already gone"

    // MARK: Sizes

    /// Free space, which never rounds up (ByteSize truncates every size).
    static func freeText(_ bytes: Int64) -> String { ByteSize(bytes).text }

    /// `bytes` floored to the precision ByteSize shows (0.1 GB, 1 MB, 1 KB), for drawing what the text says.
    static func roundedDown(_ bytes: Int64) -> Int64 {
        let bytes = max(0, bytes)
        let step: Int64 = bytes >= 1_000_000_000_000 ? 100_000_000_000
            : bytes >= 1_000_000_000 ? 100_000_000
            : bytes >= 1_000_000 ? 1_000_000
            : 1_000
        return bytes / step * step
    }
}
