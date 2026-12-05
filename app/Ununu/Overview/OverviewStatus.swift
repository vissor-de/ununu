// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// The 13 pt status next to the Overview title. Pure, so the tests can check it.
enum OverviewStatus {
    /// "Scanning, 1.2 million files", "Finding cleanable items", "Scanned 5 minutes ago", or nil.
    static func text(isScanning: Bool, filesScanned: Int?, isMatching: Bool, lastScan: Date?, now: Date,
                     calendar: Calendar = .current, locale: Locale = .current) -> String? {
        if isScanning {
            guard let filesScanned, filesScanned > 0 else { return "Scanning" }
            return "Scanning, \(fileCount(filesScanned)) \(filesScanned == 1 ? "file" : "files")"
        }
        if isMatching { return "Finding cleanable items" }
        guard let lastScan else { return nil }
        return "Scanned \(DateText.moment(lastScan, now: now, calendar: calendar, locale: locale))"
    }

    /// "Finding cleanable items, 41 of 67 rules"; without the count until the rules are loaded.
    static func finding(rulesCompleted: Int, rulesTotal: Int) -> String {
        rulesTotal > 0 ? "Finding cleanable items, \(rulesCompleted) of \(rulesTotal) rules" : "Finding cleanable items"
    }

    /// Under 1,000 exact; up to a million grouped and rounded down to hundreds ("12,400"); then "1.2 million".
    static func fileCount(_ count: Int) -> String {
        if count < 1_000 { return String(count) }
        if count < 1_000_000 {
            let rounded = count < 10_000 ? count : count / 100 * 100
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.locale = Locale(identifier: "en_US")
            return formatter.string(from: NSNumber(value: rounded)) ?? String(rounded)
        }
        let millions = (Double(count) / 100_000).rounded(.down) / 10
        return String(format: "%.1f million", millions)
    }

}
