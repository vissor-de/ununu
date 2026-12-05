// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Testing

@Suite struct ByteSizeTests {
    @Test(arguments: [
        (Int64(0), "0", "KB"),
        (Int64(1), "0", "KB"),
        (Int64(999), "0", "KB"),
        (Int64(1_000), "1", "KB"),
        (Int64(1_999), "1", "KB"),
        (Int64(820_000), "820", "KB"),
        (Int64(999_999), "999", "KB"),
        (Int64(1_000_000), "1", "MB"),
        (Int64(640_999_999), "640", "MB"),
        (Int64(999_999_999), "999", "MB"),
        (Int64(1_000_000_000), "1.0", "GB"),
        (Int64(42_600_000_000), "42.6", "GB"),
        (Int64(42_669_999_999), "42.6", "GB"),
        (Int64(999_940_000_000), "999.9", "GB"),
        (Int64(999_960_000_000), "999.9", "GB"),
        (Int64(999_999_999_999), "999.9", "GB"),
        (Int64(1_000_000_000_000), "1.0", "TB"),
        (Int64(1_099_999_999_999), "1.0", "TB"),
        (Int64(12_499_999_999_999), "12.4", "TB"),
    ])
    func boundaries(bytes: Int64, number: String, unit: String) {
        let size = ByteSize(bytes)
        #expect(size.number == number)
        #expect(size.unit == unit)
        #expect(size.text == "\(number) \(unit)")
    }

    /// The bytes a shown size stands for.
    private func value(_ size: ByteSize) -> Double {
        let scale = ["KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12][size.unit]!
        return Double(size.number)! * scale
    }

    /// The shown size is never above the true size, and less than one shown step below it.
    @Test func neverAboveTheTrueValue() {
        var bytes: Int64 = 1
        while bytes <= 100_000_000_000_000 {
            for step in [bytes, bytes * 999 / 1_000 + 1, bytes * 9_995 / 10_000, bytes * 3 - 1, bytes * 7 / 3] {
                let size = ByteSize(step)
                let shown = value(size)
                #expect(shown <= Double(step), "\(step) bytes is \(size.text)")
                let precision = ["KB": 1e3, "MB": 1e6, "GB": 1e8, "TB": 1e11][size.unit]!
                #expect(Double(step) - shown < precision, "\(step) bytes is \(size.text)")
            }
            bytes *= 10
        }
    }

    /// Doubles truncate the same way, with no floating-point step over a boundary.
    @Test func doublesTruncate() {
        #expect(ByteSize(0.3e9).text == "300 MB")
        #expect(ByteSize(4.4e9).text == "4.4 GB")
        #expect(ByteSize(42.66e9).text == "42.6 GB")
        #expect(ByteSize(999.96e9).text == "999.9 GB")
        #expect(ByteSize(-5.0).text == "0 KB")
        #expect(ByteSize(Double.nan).text == "0 KB")
        #expect(ByteSize(Double.infinity).text == "0 KB")
    }

    /// The unit changes exactly at 1 MB, 1 GB and 1,000 GB.
    @Test func unitSwitch() {
        #expect(ByteSize(Int64(999_999)).unit == "KB")
        #expect(ByteSize(Int64(1_000_000)).unit == "MB")
        #expect(ByteSize(Int64(999_999_999)).unit == "MB")
        #expect(ByteSize(Int64(1_000_000_000)).unit == "GB")
        #expect(ByteSize(Int64(999_999_999_999)).unit == "GB")
        #expect(ByteSize(Int64(1_000_000_000_000)).unit == "TB")
    }

    /// Up to 999.9 TB, the largest size a 4-digit TB value holds.
    @Test func neverMoreThanFourDigits() {
        var bytes: Int64 = 1
        while bytes <= 100_000_000_000_000 {
            for step in [bytes, bytes * 999 / 1_000 + 1, bytes * 9_995 / 10_000] {
                let digits = ByteSize(step).number.filter(\.isNumber).count
                #expect(digits <= 4, "\(step) bytes is \(ByteSize(step).text)")
            }
            bytes *= 10
        }
    }
}

@Suite struct DialModelTests {
    private func model(_ state: DialModel.State, scanned: Double = 0) -> DialModel {
        DialModel(state: state, usedFraction: 0.832, cleanableStart: 0.746, cleanableFraction: state == .done ? 0.086 : 0.037,
                  scannedFraction: scanned, bytes: 0, subtitle: "")
    }

    @Test func scanningSweepsFromTheLeftWithALavenderHead() {
        let dial = model(.scanning, scanned: 0.56)
        let ticks = (0..<DialModel.tickCount).map { dial.tick($0) }
        let used = ticks.prefix { $0.tint == .used }.count
        #expect(used == 38)  // 0.832 × 0.56 = 0.466 of 80 ticks
        let head = ticks.dropFirst(used).prefix { $0.tint == .cleanable }
        #expect((2...4).contains(head.count))
        #expect(head.map(\.opacity) == head.map(\.opacity).sorted(by: >))
        #expect(ticks.dropFirst(used + head.count).allSatisfy { $0.tint == .pending })
        // Reduce Motion: no sweep head.
        #expect(!(0..<DialModel.tickCount).map { dial.tick($0, sweep: false) }.contains { $0.tint == .cleanable })
    }

    @Test func findingShowsFoundAndExpected() {
        let ticks = (0..<DialModel.tickCount).map { model(.finding).tick($0) }
        #expect(ticks.contains { $0.tint == .cleanable && $0.opacity == 1 })
        #expect(ticks.contains { $0.tint == .cleanable && $0.opacity == 0.32 })
        #expect(ticks.last?.tint == .free)
        #expect(ticks.first?.tint == .used)
    }

    @Test func doneHasNoPendingTicks() {
        let ticks = (0..<DialModel.tickCount).map { model(.done).tick($0) }
        #expect(!ticks.contains { $0.tint == .pending })
        #expect(ticks.allSatisfy { $0.opacity == 1 })
        #expect(model(.done).tick(59).tint == .used)       // 0.7375
        #expect(model(.done).tick(60).tint == .cleanable)  // 0.75
        #expect(model(.done).tick(67).tint == .free)       // 0.8375
    }
}
