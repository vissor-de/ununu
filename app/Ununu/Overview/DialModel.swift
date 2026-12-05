// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// What the Overview dial shows. All fractions are of the whole disk (0 to 1) except `scannedFraction`.
struct DialModel: Equatable, Sendable {
    enum State: Equatable, Sendable { case scanning, finding, done }

    var state: State
    /// Used space, cleanable included: where free space starts.
    var usedFraction: Double
    /// Where the cleanable range starts (done: used − ready to free; finding: used − the expected cleanable).
    var cleanableStart: Double
    /// The cleanable part found, from `cleanableStart`. In done it reaches `usedFraction`.
    var cleanableFraction: Double
    /// Scanning only: scanned bytes / used bytes.
    var scannedFraction: Double
    /// The big number, as bytes; `number` and `unit` are its ByteSize.
    var bytes: Double
    var subtitle: String
    /// Done with a cleanable part: "up to" directly above the number, which is an estimate. Nil for measured
    /// numbers (free space) and while scanning.
    var estimateLine: String? = nil
    /// Done with nothing to clean: the green check and "Your Mac is tidy" in place of the number, no end dot.
    var tidy = false
    /// Scanning only: the used space the scanned bytes count towards, for VoiceOver ("231.4 of 410.8 gigabytes").
    var ofBytes: Double? = nil

    /// The lavender dot on the outer disc where cleanable ends: done with a cleanable part only.
    var showsEndDot: Bool { state == .done && !tidy && cleanableFraction > 0 }

    var number: String { ByteSize(bytes).number }
    var unit: String { ByteSize(bytes).unit }
}

/// One tick's look.
struct TickStyle: Equatable {
    enum Tint: Equatable { case used, cleanable, free, pending }
    var tint: Tint
    var opacity: Double = 1
}

extension DialModel {
    static let tickCount = 81
    /// The lavender head of the scan sweep, as a fraction of the disk (Overview.html: 0.045, about 3 ticks).
    fileprivate static let headLength = 0.045

    /// Tick `index` covers the fraction index / 80 of the disk.
    func tick(_ index: Int, sweep: Bool = true) -> TickStyle {
        let f = Double(index) / Double(Self.tickCount - 1)
        switch state {
        case .scanning:
            let scanned = usedFraction * min(1, max(0, scannedFraction))
            if f < scanned { return TickStyle(tint: .used) }
            if sweep, f < scanned + Self.headLength {
                return TickStyle(tint: .cleanable, opacity: 1 - (f - scanned) / Self.headLength * 0.6)
            }
            return TickStyle(tint: .pending)
        case .finding:
            if f < cleanableStart { return TickStyle(tint: .used) }
            if f < cleanableStart + cleanableFraction { return TickStyle(tint: .cleanable) }
            if f < usedFraction { return TickStyle(tint: .cleanable, opacity: 0.32) }
            return TickStyle(tint: .free)
        case .done:
            if f < cleanableStart { return TickStyle(tint: .used) }
            if f < usedFraction { return TickStyle(tint: .cleanable) }
            return TickStyle(tint: .free)
        }
    }
}
