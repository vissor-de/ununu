// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// The one size format of the app (design/README.md "Sizes on screen"), decimal units like Finder:
/// 1 KB = 1,000 bytes. Under 1 MB: KB, no decimal. Under 1 GB: MB, no decimal. Under 1,000 GB: GB, one decimal.
/// From 1,000 GB: TB, one decimal.
///
/// Sizes never round up (docs/04, honesty rules): the value is truncated to the shown precision, so the text is
/// never more than the true size. 42.66 GB is "42.6 GB", 999.96 GB is "999.9 GB", 999,999 bytes is "999 KB" and
/// anything under 1,000 bytes is "0 KB". Truncation never reaches 1,000 in a unit, so a size has at most 4 digits
/// up to 999.9 TB. Computed in whole bytes, so no floating-point error can push a value over a boundary.
///
/// Number and unit are separate so the Overview dial can style them apart.
struct ByteSize: Equatable, Sendable {
    let number: String
    let unit: String

    /// "42.6 GB".
    var text: String { "\(number) \(unit)" }

    init<Bytes: BinaryInteger>(_ bytes: Bytes) {
        self.init(whole: bytes <= 0 ? 0 : UInt64(clamping: bytes))
    }

    init(_ bytes: Double) {
        guard bytes.isFinite, bytes > 0 else { self.init(whole: 0); return }
        self.init(whole: bytes >= Double(UInt64.max) ? UInt64.max : UInt64(bytes.rounded(.down)))
    }

    private init(whole bytes: UInt64) {
        switch bytes {
        case ..<1_000_000:
            (number, unit) = (String(bytes / 1_000), "KB")
        case ..<1_000_000_000:
            (number, unit) = (String(bytes / 1_000_000), "MB")
        case ..<1_000_000_000_000:
            let tenths = bytes / 100_000_000
            (number, unit) = ("\(tenths / 10).\(tenths % 10)", "GB")
        default:
            let tenths = bytes / 100_000_000_000
            (number, unit) = ("\(tenths / 10).\(tenths % 10)", "TB")
        }
    }
}

extension ByteSize {
    /// For VoiceOver, units in words: "8.0 gigabytes", "1 megabyte".
    var spoken: String {
        let word = switch unit {
        case "KB": "kilobyte"
        case "MB": "megabyte"
        case "GB": "gigabyte"
        default: "terabyte"
        }
        return "\(number) \(word)\(number == "1" ? "" : "s")"
    }
}
