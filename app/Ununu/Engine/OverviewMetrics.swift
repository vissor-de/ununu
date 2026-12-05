// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules
import UnunuSafety
import UnunuScan

/// One rule match with its rule and whether it is in use right now.
struct MatchedItem: Sendable, Equatable {
    var result: RuleMatchResult
    /// The rule with the age limit of the scan's settings.
    var rule: Rule
    var inUse: InUseState
    /// The rule's own age limit in the library, before the settings; nil when `rule` already has it. Cleanable uses
    /// it to apply a new age setting without scanning again.
    var ownStaleDays: Int? = nil
}

/// Bytes ready to free in one rule category.
struct CategoryTotal: Codable, Sendable, Equatable {
    var category: RuleCategory
    var bytes: Int64

    var name: String { category.displayName }
    var icon: IconName { category.icon }
}

/// What the Overview shows from the last match, kept in UserDefaults ("lastOverviewSummary") so the numbers appear
/// at once on the next launch.
struct OverviewSummary: Codable, Sendable, Equatable {
    var readyToFreeBytes: Int64
    var categories: [CategoryTotal]
    var savedAt: Date
}

/// The Overview numbers. Pure: no I/O.
struct OverviewMetrics: Sendable, Equatable {
    var totalBytes: Int64
    /// What macOS reports as used (total − available for important usage).
    var usedBytes: Int64
    /// Available for important usage, what macOS Settings shows.
    var freeBytes: Int64
    /// Free items whose rule is not `never`. Shared bytes are never counted (allocatedSize already excludes them).
    var readyToFreeBytes: Int64
    /// Above 0 only, largest first.
    var categories: [CategoryTotal]

    init(capacity: VolumeCapacity, matches: [MatchedItem]) {
        self.init(capacity: capacity, summary: Self.summarize(matches))
    }

    init(capacity: VolumeCapacity, summary: OverviewSummary) {
        self.init(capacity: capacity, readyToFreeBytes: summary.readyToFreeBytes, categories: summary.categories)
    }

    private init(capacity: VolumeCapacity, readyToFreeBytes: Int64, categories: [CategoryTotal]) {
        totalBytes = max(0, capacity.totalBytes)
        freeBytes = min(totalBytes, max(0, capacity.availableForImportantUsageBytes))
        usedBytes = totalBytes - freeBytes
        self.readyToFreeBytes = max(0, readyToFreeBytes)
        self.categories = categories.filter { $0.bytes > 0 }.sorted {
            $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.category.rawValue < $1.category.rawValue
        }
    }

    /// In the ready-to-free total: not in use, and the rule may remove it.
    static func counts(_ item: MatchedItem) -> Bool {
        item.inUse == .free && item.rule.safety != .never
    }

    // MARK: Gauge

    /// Used space that stays after cleaning: used − ready to free.
    var usedAfterCleaningBytes: Int64 { max(0, usedBytes - min(readyToFreeBytes, usedBytes)) }
    var cleanableBytes: Int64 { min(readyToFreeBytes, usedBytes) }

    /// Fractions of the total: used, cleanable and free sum to 1.
    var usedFraction: Double { fraction(usedAfterCleaningBytes) }
    var cleanableFraction: Double { fraction(cleanableBytes) }
    var freeFraction: Double { max(0, 1 - usedFraction - cleanableFraction) }

    private func fraction(_ bytes: Int64) -> Double {
        totalBytes > 0 ? Double(bytes) / Double(totalBytes) : 0
    }

    // MARK: Text (sizes through ByteSize)

    /// "Used 368.2 GB".
    var usedLegend: String { "Used \(ByteSize(usedAfterCleaningBytes).text)" }
    /// "Cleanable up to 42.6 GB": an estimate.
    var cleanableLegend: String { SizeLabels.cleanableLegend(readyToFreeBytes) }
    /// "Free 83.2 GB", rounded down like the dial's number when there is nothing to clean.
    var freeLegend: String { "Free \(EdgeStates.freeText(freeBytes))" }
}

extension OverviewMetrics {
    /// The per-category totals of a match, independent of the capacity.
    static func summarize(_ matches: [MatchedItem]) -> OverviewSummary {
        var byCategory: [RuleCategory: Int64] = [:]
        for item in matches where counts(item) { byCategory[item.rule.category, default: 0] += max(0, item.result.allocatedSize) }
        let categories = byCategory.filter { $0.value > 0 }.map { CategoryTotal(category: $0.key, bytes: $0.value) }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.category.rawValue < $1.category.rawValue }
        return OverviewSummary(readyToFreeBytes: categories.reduce(0) { $0 + $1.bytes }, categories: categories, savedAt: Date())
    }
}
