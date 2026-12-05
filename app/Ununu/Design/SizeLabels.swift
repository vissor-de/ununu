// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// Every size label that says how much space a clean frees, in one place (docs/04, honesty rules).
///
/// An estimate is what a clean will probably free, before it runs: it always says "up to", because shared copies,
/// purgeable space and items that change on the way can make the real gain smaller. A measurement is what was
/// freed, read from the disk before and after: it never says "up to". Sizes come from ByteSize, which never rounds
/// up. Pure.
enum SizeLabels {
    /// The words every estimate carries.
    static let upTo = "up to"

    // MARK: Estimates

    /// The line above an estimated big number (Overview dial, Review).
    static let estimateLine = upTo

    /// Review's button: "Clean up to 28.9 GB".
    static func cleanButton(_ bytes: Int64) -> String { "Clean \(upTo) \(ByteSize(bytes).text)" }

    /// Cleanable header: "31 items, up to 42.6 GB".
    static func cleanableHeader(count: Int, bytes: Int64) -> String {
        "\(count) \(count == 1 ? "item" : "items"), \(upTo) \(ByteSize(bytes).text)"
    }

    /// Cleanable bottom bar, the selected total: "up to 28.9 GB".
    static func selectedTotal(_ bytes: Int64) -> String { "\(upTo) \(ByteSize(bytes).text)" }

    /// Overview legend: "Cleanable up to 42.6 GB".
    static func cleanableLegend(_ bytes: Int64) -> String { "Cleanable \(upTo) \(ByteSize(bytes).text)" }

    /// Space map detail: "Up to 4.4 GB can be cleaned".
    static func canBeCleaned(_ bytes: Int64) -> String { "Up to \(ByteSize(bytes).text) can be cleaned" }

    /// Review, when the Trash is not emptied: "Up to 4.4 GB frees up when you empty the Trash".
    static func freesWhenTrashIsEmptied(_ bytes: Int64) -> String {
        "Up to \(ByteSize(bytes).text) frees up when you empty the Trash"
    }

    /// Under the running total while cleaning: "removed of up to 28.9 GB". Both numbers are estimates until the
    /// disk is measured on Done.
    static func cleaningProgress(_ total: Int64) -> String { "removed of \(upTo) \(ByteSize(total).text)" }

    // MARK: Measurements

    /// Done, History: "28.4 GB freed".
    static func freed(_ bytes: Int64) -> String { "\(ByteSize(bytes).text) freed" }

    /// Free space anywhere (sidebar, Review and Done bars, History): "83.2 GB".
    static func free(_ bytes: Int64) -> String { ByteSize(bytes).text }

    /// Whether `label` reads as an estimate: "up to" as its own words, before a size or alone ("Up to date" is not).
    static func saysUpTo(_ label: String) -> Bool {
        label.lowercased().range(of: #"(^|\s)up to(\s+\d|$)"#, options: .regularExpression) != nil
    }
}
