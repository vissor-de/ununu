// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuRules

/// Estimates say "up to"; measurements never do (docs/04, honesty rules).
@Suite struct HonestyTests {
    private static let bytes: [Int64] = [0, 999, 4_400_000_000, 42_660_000_000, 999_960_000_000, 1_200_000_000_000]

    /// Every label for what a clean will probably free.
    private static func estimates(_ bytes: Int64) -> [String] {
        [
            SizeLabels.estimateLine,
            SizeLabels.cleanButton(bytes),
            SizeLabels.cleanableHeader(count: 1, bytes: bytes),
            SizeLabels.cleanableHeader(count: 31, bytes: bytes),
            SizeLabels.selectedTotal(bytes),
            SizeLabels.cleanableLegend(bytes),
            SizeLabels.canBeCleaned(bytes),
            SizeLabels.freesWhenTrashIsEmptied(bytes),
            SizeLabels.cleaningProgress(bytes),
        ]
    }

    /// Every label for what was measured on the disk.
    private static func measurements(_ bytes: Int64) -> [String] {
        [
            SizeLabels.freed(bytes),
            SizeLabels.free(bytes),
            EdgeStates.freeText(bytes),
            EdgeStates.tidySubtitle(bytes),
            EdgeStates.freeOnDiskLine(bytes),
            Notice.almostFull(freeBytes: bytes).text(now: Date()),
        ]
    }

    @Test(arguments: bytes)
    func everyEstimateSaysUpTo(bytes: Int64) {
        for label in Self.estimates(bytes) {
            #expect(SizeLabels.saysUpTo(label), "\(label)")
        }
    }

    @Test(arguments: bytes)
    func noMeasurementSaysUpTo(bytes: Int64) {
        for label in Self.measurements(bytes) {
            #expect(!SizeLabels.saysUpTo(label), "\(label)")
        }
    }

    @Test func labelsReadAsDesigned() {
        #expect(SizeLabels.cleanButton(28_900_000_000) == "Clean up to 28.9 GB")
        #expect(SizeLabels.cleanableHeader(count: 31, bytes: 42_660_000_000) == "31 items, up to 42.6 GB")
        #expect(SizeLabels.cleanableHeader(count: 1, bytes: 1_000_000) == "1 item, up to 1 MB")
        #expect(SizeLabels.selectedTotal(28_999_999_999) == "up to 28.9 GB")
        #expect(SizeLabels.freed(28_449_999_999) == "28.4 GB freed")
    }

    /// The dial's "up to" line shows only above an estimate: never on a measured number such as free space.
    @Test func dialEstimateLineOnlyOnEstimates() {
        #expect(EdgeStates.tidyDial(usedFraction: 0.8, freeBytes: 83_200_000_000).estimateLine == nil)
        #expect(EdgeStates.dialWithoutCleanable(usedFraction: 0.8, freeBytes: 1, subtitle: EdgeStates.rulesFailedSubtitle)
            .estimateLine == nil)
    }

    @Test func saysUpToNeedsTheWords() {
        #expect(SizeLabels.saysUpTo("up to"))
        #expect(SizeLabels.saysUpTo("Up to 4.4 GB can be cleaned"))
        #expect(!SizeLabels.saysUpTo("Cleaned up today"))
        #expect(!SizeLabels.saysUpTo("Up to date"))
    }
}

/// Features that are not built in stay out of the interface.
@Suite struct AppFeaturesTests {
    @Test func appUpdatesAreHiddenUntilSparkleExists() {
        #expect(AppFeatures.appUpdates == false)
    }

    @Test func ruleUpdatesFollowTheTrustedKeys() {
        #expect(AppFeatures.ruleUpdates == !TrustedKeys.rules.isEmpty)
    }
}

/// The version comes from the bundle, never from a literal.
@Suite struct AppVersionTests {
    @Test func textsFromTheInfoDictionary() {
        let info: [String: Any] = ["CFBundleShortVersionString": "1.0.0", "CFBundleVersion": "1"]
        #expect(AppVersion.sidebarText(info) == "v1.0.0")
        #expect(AppVersion.aboutText(info) == "Version 1.0.0 (1)")
        #expect(AppVersion.sidebarText(["CFBundleShortVersionString": "2.3.4"]) == "v2.3.4")
    }

    @Test func projectIsVersionOneZeroZero() throws {
        let yml = try String(contentsOf: ItemIconTests.repo.appendingPathComponent("app/project.yml"), encoding: .utf8)
        #expect(yml.contains(#"MARKETING_VERSION: "1.0.0""#))
        #expect(yml.contains(#"CURRENT_PROJECT_VERSION: "1""#))
    }
}
