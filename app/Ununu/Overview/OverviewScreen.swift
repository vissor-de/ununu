// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuRules
import UnunuScan

/// Overview: header with scan status and Rescan, the categories on the left, the dial card on the right, in three
/// states (scanning, finding, done) driven by ScanController. Matches design/screens/Overview*.png,
/// OverviewScanning*.png and OverviewFinding*.png; values from design/source/Overview.html.
struct OverviewScreen: View {
    fileprivate static let listSlots = 6

    let model: AppModel
    private var scan: ScanController { model.scan }

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                SectionHeader(title: "Overview", status: status(now: context.date),
                              statusColor: state == .done && scan.scanFailed ? Palette.errorText : Palette.text2) {
                    SecondaryButton(title: "Rescan", icon: .refresh, iconPlacement: .leading, iconSize: 15, spacing: 7,
                                    height: 32, horizontalPadding: 14, fill: Palette.raised) {
                        scan.rescan()
                    }
                    .opacity(scan.isRunning || scan.phase == .idle ? 0.4 : 1)
                    .disabled(scan.isRunning || scan.phase == .idle)
                }
            }
            NoticeSlot(notice: model.notice(for: .overview), leading: 40, trailing: 32, top: 32) { model.perform($0) }
            // Long content scrolls with the whole main area (README); the card fills at least the visible height.
            GeometryReader { viewport in
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 48) {
                        CategoryList(content: listContent) { model.showCleanable(category: $0) }
                        DialCard(dial: dial, metrics: scan.hasMatched ? model.overviewMetrics : nil, failure: noCacheReason,
                                 retry: { scan.rescan() }) { model.showCleanable() }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.top, 32)
                    .padding(.trailing, 32)
                    .padding(.bottom, 32)
                    .padding(.leading, 40)
                    .frame(minHeight: viewport.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private var state: DialModel.State {
        switch scan.phase {
        case .idle, .scanning: .scanning
        case .finding: .finding
        case .done: .done
        }
    }

    private func status(now: Date) -> String? {
        switch state {
        case .scanning:
            return OverviewStatus.text(isScanning: true, filesScanned: scan.filesScanned, isMatching: false,
                                       lastScan: nil, now: now)
        case .finding:
            return OverviewStatus.finding(rulesCompleted: scan.rulesCompleted, rulesTotal: scan.rulesTotal)
        case .done:
            if scan.scanFailed { return EdgeStates.scanFailedStatus }
            if scan.rulesFailed { return EdgeStates.rulesFailedStatus }
            if model.settingsChanged { return "Settings changed" }
            return OverviewStatus.text(isScanning: false, filesScanned: nil, isMatching: false,
                                       lastScan: scan.lastScanDate, now: now)
        }
    }

    /// Scan failed with no cached scan: the card shows the message state with this reason.
    private var noCacheReason: String? {
        if state == .done, case .noCache(let reason)? = scan.failure { return reason }
        return nil
    }

    // MARK: Dial

    private var dial: DialModel {
        let capacity = scan.currentCapacity
        let total = Double(max(0, capacity?.totalBytes ?? 0))
        let free = Double(min(max(0, capacity?.availableForImportantUsageBytes ?? 0), capacity?.totalBytes ?? 0))
        let used = total - free
        func fraction(_ bytes: Double) -> Double { total > 0 ? min(1, max(0, bytes / total)) : 0 }
        let usedFraction = fraction(used)

        switch state {
        case .scanning:
            return DialModel(state: .scanning, usedFraction: usedFraction, cleanableStart: usedFraction,
                             cleanableFraction: 0,
                             scannedFraction: used > 0 ? Double(scan.scannedBytes) / used : 0,
                             bytes: Double(scan.scannedBytes),
                             subtitle: "Scanned of \(ByteSize(used).text) used", ofBytes: used)
        case .finding:
            // The range still to find is what the last scan found, until this one finds more.
            let expected = min(used, Double(max(scan.foundBytes, scan.savedSummary?.readyToFreeBytes ?? 0)))
            let found = min(expected, Double(scan.foundBytes))
            return DialModel(state: .finding, usedFraction: usedFraction, cleanableStart: fraction(used - expected),
                             cleanableFraction: fraction(found), scannedFraction: 1, bytes: Double(scan.foundBytes),
                             subtitle: "Found so far")
        case .done:
            let metrics = model.overviewMetrics
            // The rules did not load: used and free only, the free space as the number.
            if scan.rulesFailed {
                return EdgeStates.dialWithoutCleanable(usedFraction: usedFraction, freeBytes: Int64(free),
                                                       subtitle: EdgeStates.rulesFailedSubtitle)
            }
            // Nothing to clean: "Your Mac is tidy".
            if isTidy {
                return EdgeStates.tidyDial(usedFraction: usedFraction, freeBytes: Int64(free))
            }
            let ready = Double(metrics?.cleanableBytes ?? 0)
            return DialModel(state: .done, usedFraction: usedFraction, cleanableStart: fraction(used - ready),
                             cleanableFraction: fraction(ready), scannedFraction: 1,
                             bytes: Double(metrics?.readyToFreeBytes ?? 0),
                             subtitle: "Ready to free", estimateLine: SizeLabels.estimateLine)
        }
    }

    /// Done, matched, the rules loaded, and nothing that is not in use can be cleaned.
    private var isTidy: Bool {
        state == .done && noCacheReason == nil
            && EdgeStates.isNothingToClean(hasMatched: scan.hasMatched, readyToFreeBytes: model.overviewMetrics?.readyToFreeBytes ?? 0,
                                           rulesFailed: scan.rulesFailed)
    }

    // MARK: Categories

    private var listContent: CategoryList.Content {
        switch state {
        case .scanning:
            return CategoryList.Content(rows: [], placeholders: Self.listSlots, filledFirst: false, tidy: false)
        case .finding:
            var rows: [CategoryTotal] = []
            for category in scan.completedCategories {
                let bytes: Int64 = scan.foundByCategory[category] ?? 0
                if bytes > 0 { rows.append(CategoryTotal(category: category, bytes: bytes)) }
            }
            rows.sort { (a: CategoryTotal, b: CategoryTotal) -> Bool in
                a.bytes != b.bytes ? a.bytes > b.bytes : a.category.rawValue < b.category.rawValue
            }
            let open = scan.libraryCategories.isEmpty
                ? Self.listSlots
                : scan.libraryCategories.subtracting(scan.completedCategories).count
            let placeholders = min(open, max(0, Self.listSlots - rows.count))
            return CategoryList.Content(rows: rows, placeholders: placeholders, filledFirst: false, tidy: false)
        case .done:
            if noCacheReason != nil {
                return CategoryList.Content(rows: [], placeholders: 0, filledFirst: true, tidy: false)
            }
            if isTidy {
                // Each category with the green check in place of its size.
                let rows = EdgeStates.tidyCategories(scan.libraryCategories, limit: Self.listSlots)
                    .map { CategoryTotal(category: $0, bytes: 0) }
                return CategoryList.Content(rows: rows, placeholders: 0, filledFirst: false, tidy: true)
            }
            let rows = model.overviewMetrics?.categories ?? []
            return CategoryList.Content(rows: rows, placeholders: 0, filledFirst: true, tidy: false)
        }
    }
}
