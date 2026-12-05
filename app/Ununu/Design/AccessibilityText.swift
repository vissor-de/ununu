// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// What VoiceOver reads for the app's composite elements, in one place so it can be tested without a window. Rows
/// read as one element with a short summary; the sub line, where there is one, is the element's value. Sizes are
/// spoken in words ("8.0 gigabytes"). Pure.
enum AccessibilityText {
    // MARK: Cleanable

    /// "npm cache, Safe, 8.0 gigabytes, selected". A row with nothing to clean reads its size on disk, then in use or
    /// kept and the reason: "Claude VM bundles, 2.1 gigabytes, in use, Claude is open", "iOS runtime, 8.3 gigabytes,
    /// kept, Newest iOS runtime (27.2)".
    static func cleanableRow(name: String, tag: String, bytes: Int64, state: CheckState,
                             held: (kind: HoldKind, reason: String)? = nil) -> String {
        if let held {
            return "\(name), \(ByteSize(bytes).spoken), \(held.kind.spoken), \(held.reason)"
        }
        return "\(name), \(tag), \(ByteSize(bytes).spoken), \(checkState(state))"
    }

    static func checkState(_ state: CheckState) -> String {
        switch state {
        case .checked: "selected"
        case .mixed: "partly selected"
        case .empty: "not selected"
        }
    }

    // MARK: Overview dial

    /// "Ready to free, up to 42.6 gigabytes"; "Scanning, 231.4 of 410.8 gigabytes"; "Finding what can be cleaned,
    /// 3.1 gigabytes found so far"; "Your Mac is tidy, 83.2 GB free on your disk".
    static func dial(_ dial: DialModel) -> String {
        if dial.tidy { return "\(EdgeStates.tidyTitle), \(dial.subtitle)" }
        let size = ByteSize(dial.bytes)
        switch dial.state {
        case .scanning:
            guard let of = dial.ofBytes.map(ByteSize.init) else { return "Scanning, \(size.spoken) scanned" }
            if of.unit == size.unit {
                return "Scanning, \(size.number) of \(of.spoken)"
            }
            return "Scanning, \(size.spoken) of \(of.spoken)"
        case .finding:
            return "Finding what can be cleaned, \(size.spoken) found so far"
        case .done:
            if let line = dial.estimateLine {
                return "\(dial.subtitle), \(line) \(size.spoken)"
            }
            return "\(dial.subtitle), \(size.spoken)"
        }
    }

    // MARK: Space map

    /// "Developer tools, 48.2 gigabytes, up to 12.1 gigabytes can be cleaned"; "Free, 83.2 gigabytes".
    static func mapTile(name: String, bytes: Int64, cleanableBytes: Int64) -> String {
        var text = "\(name), \(ByteSize(bytes).spoken)"
        if cleanableBytes > 0 {
            text += ", \(SizeLabels.upTo) \(ByteSize(cleanableBytes).spoken) can be cleaned"
        }
        return text
    }

    /// The hint on a map tile: what Return or a second click does.
    static func mapTileHint(canDrill: Bool, selected: Bool) -> String {
        if !canDrill { return selected ? "" : "Shows its details" }
        return selected ? "Opens it" : "Shows its details. Press again to open it"
    }

    // MARK: Lists

    /// "Parallels.pvm, 64.2 gigabytes, selected".
    static func largeFile(name: String, bytes: Int64, selected: Bool) -> String {
        "\(name), \(ByteSize(bytes).spoken)" + (selected ? ", selected" : "")
    }

    /// "npm cache, 8.0 gigabytes".
    static func historyItem(name: String, bytes: Int64) -> String {
        "\(name), \(ByteSize(bytes).spoken)"
    }

    /// A step while cleaning or on Done: "npm cache, Done, 8.0 gigabytes".
    static func step(name: String, status: String, bytes: Int64) -> String {
        "\(name), \(status), \(ByteSize(bytes).spoken)"
    }
}

extension AccessibilityText {
    // MARK: Announcements (posted once, when something finishes or appears; never on every tick)

    /// When a scan finishes.
    static func scanFinished(failed: Bool, readyToFreeBytes: Int64?) -> String {
        if failed { return "The scan could not finish" }
        guard let bytes = readyToFreeBytes, bytes > 0 else { return "Scan finished, nothing to clean" }
        return "Scan finished, up to \(ByteSize(bytes).spoken) can be cleaned"
    }

    /// When a clean ends: "Done, 28.4 gigabytes freed"; "Stopped, 3.0 gigabytes freed".
    static func cleanFinished(title: String, freedBytes: Int64) -> String {
        "\(title), \(ByteSize(freedBytes).spoken) freed"
    }

    /// When Put back fails for an item.
    static func putBackFailed(name: String, reason: String) -> String {
        "\(name) was not put back. \(reason)"
    }
}
