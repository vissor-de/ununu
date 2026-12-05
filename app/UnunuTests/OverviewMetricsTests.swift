// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuRules
import UnunuSafety
import UnunuScan

private let gb: Int64 = 1_000_000_000

private func capacity(total: Int64 = 494 * gb, free: Int64 = 83_200_000_000) -> VolumeCapacity {
    VolumeCapacity(path: "/System/Volumes/Data", mountPoint: "/System/Volumes/Data", volumeName: "Data",
                   fileSystem: "apfs", totalBytes: total, availableBytes: free, availableForImportantUsageBytes: free,
                   availableForOpportunisticUsageBytes: free, readAt: Date())
}

private func item(_ id: String, _ category: RuleCategory, _ bytes: Int64, safety: SafetyLevel = .safe,
                  inUse: InUseState = .free) -> MatchedItem {
    let rule = Rule(id: id, name: id, category: category, explain: "e", after: "a", safety: safety, stage: 1,
                    source: "test", match: .path(PathMatch(paths: ["~/\(id)"])), action: RuleAction(preferred: .trash))
    let result = RuleMatchResult(ruleId: id, path: "/Users/test/\(id)", kind: .folder, allocatedSize: bytes,
                                 fileCount: 1, newestModification: nil, fullyReadable: true)
    return MatchedItem(result: result, rule: rule, inUse: inUse)
}

@Suite struct OverviewMetricsTests {
    @Test func inUseAndNeverAreNotReadyToFree() {
        let metrics = OverviewMetrics(capacity: capacity(), matches: [
            item("a", .developer, 10 * gb),
            item("b", .developer, 5 * gb, inUse: .inUse([.appRunning(name: "Xcode")])),
            item("c", .system, 7 * gb, safety: .never),
            item("d", .downloads, 2 * gb, safety: .review),
        ])
        #expect(metrics.readyToFreeBytes == 12 * gb)
        #expect(metrics.categories.map(\.category) == [.developer, .downloads])
        #expect(metrics.categories.first?.bytes == 10 * gb)
    }

    @Test func categoriesAreSortedLargestFirst() {
        let metrics = OverviewMetrics(capacity: capacity(), matches: [
            item("a", .creative, 1 * gb), item("b", .developer, 20 * gb), item("c", .apps, 3 * gb),
            item("d", .creative, 4 * gb), item("e", .aiTools, 3 * gb),
        ])
        #expect(metrics.categories.map(\.category) == [.developer, .creative, .aiTools, .apps])
        #expect(metrics.categories.map(\.bytes) == [20 * gb, 5 * gb, 3 * gb, 3 * gb])
    }

    @Test func zeroCategoriesAreHidden() {
        let metrics = OverviewMetrics(capacity: capacity(), matches: [
            item("a", .developer, 0), item("b", .browsers, 2 * gb), item("c", .leftovers, 4 * gb, inUse: .inUse([])),
        ])
        #expect(metrics.categories.map(\.category) == [.browsers])
        let empty = OverviewMetrics(capacity: capacity(), matches: [])
        #expect(empty.categories.isEmpty)
        #expect(empty.readyToFreeBytes == 0)
    }

    @Test(arguments: [Int64(0), 42_600_000_000, 600 * gb])
    func fractionsSumToOne(ready: Int64) {
        let metrics = OverviewMetrics(capacity: capacity(), matches: ready == 0 ? [] : [item("a", .developer, ready)])
        let sum = metrics.usedFraction + metrics.cleanableFraction + metrics.freeFraction
        #expect(abs(sum - 1) < 1e-9)
        #expect(metrics.usedFraction >= 0 && metrics.cleanableFraction >= 0 && metrics.freeFraction >= 0)
    }

    @Test func fractionsOfAnEmptyVolume() {
        let metrics = OverviewMetrics(capacity: capacity(total: 0, free: 0), matches: [])
        #expect(metrics.usedFraction == 0)
        #expect(metrics.freeFraction == 1)
    }

    @Test func legendUsesByteSize() {
        // 494 GB total, 83.2 GB free: used 410.8 GB, of which 42.6 GB is cleanable.
        let metrics = OverviewMetrics(capacity: capacity(), matches: [item("a", .developer, 42_600_000_000)])
        #expect(metrics.usedLegend == "Used 368.2 GB")
        #expect(metrics.cleanableLegend == "Cleanable up to 42.6 GB")
        #expect(metrics.freeLegend == "Free 83.2 GB")
    }

    @Test func savedSummaryRoundTrips() throws {
        let summary = OverviewMetrics.summarize([item("a", .developer, 3 * gb), item("b", .apps, 1 * gb)])
        let decoded = try JSONDecoder().decode(OverviewSummary.self, from: JSONEncoder().encode(summary))
        #expect(decoded == summary)
        #expect(OverviewMetrics(capacity: capacity(), summary: decoded).readyToFreeBytes == 4 * gb)
    }
}

@Suite struct OverviewStatusTests {
    @Test func findingStatus() {
        #expect(OverviewStatus.finding(rulesCompleted: 41, rulesTotal: 67) == "Finding cleanable items, 41 of 67 rules")
        #expect(OverviewStatus.finding(rulesCompleted: 0, rulesTotal: 0) == "Finding cleanable items")
    }

    @Test func fileCounts() {
        #expect(OverviewStatus.fileCount(999) == "999")
        #expect(OverviewStatus.fileCount(1_234) == "1,234")
        #expect(OverviewStatus.fileCount(12_437) == "12,400")
        #expect(OverviewStatus.fileCount(1_234_567) == "1.2 million")
    }

    @Test func statusText() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(OverviewStatus.text(isScanning: true, filesScanned: 1_250_000, isMatching: false, lastScan: nil, now: now)
                == "Scanning, 1.2 million files")
        #expect(OverviewStatus.text(isScanning: false, filesScanned: nil, isMatching: true, lastScan: nil, now: now)
                == "Finding cleanable items")
        #expect(OverviewStatus.text(isScanning: false, filesScanned: nil, isMatching: false,
                                    lastScan: now.addingTimeInterval(-20), now: now) == "Scanned just now")
        #expect(OverviewStatus.text(isScanning: false, filesScanned: nil, isMatching: false,
                                    lastScan: now.addingTimeInterval(-300), now: now) == "Scanned 5 minutes ago")
    }

    @Test func todayAt() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 18))!
        let earlier = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 14, minute: 20))!
        let text = DateText.moment(earlier, now: now, calendar: calendar, locale: Locale(identifier: "en_GB"))
        #expect(text == "today at 14:20")
    }
}
