// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CoreGraphics
import Foundation
import Testing

/// Every text colour pair, checked as data against design/tokens.json (WCAG 2.x, alpha composited).
@Suite struct ContrastTests {
    /// One appearance's colours: base and semantic tokens together.
    static func colours(_ appearance: ContrastPairs.Appearance) throws -> [String: String] {
        let data = try Data(contentsOf: ItemIconTests.repo.appendingPathComponent("design/tokens.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let base = try #require(json[appearance.rawValue] as? [String: String])
        let semantic = try #require((json["semantic"] as? [String: Any])?[appearance.rawValue] as? [String: String])
        return base.merging(semantic) { first, _ in first }
    }

    @Test func everyTextPairMeetsItsMinimum() throws {
        for appearance in ContrastPairs.Appearance.allCases {
            let colours = try Self.colours(appearance)
            for pair in ContrastPairs.pairs where pair.appearances.contains(appearance) {
                let ratio = try #require(ContrastPairs.ratio(of: pair, colours: colours), "\(pair.place)")
                #expect(ratio >= pair.minimum, "\(pair.place) \(appearance): \(String(format: "%.2f", ratio))")
            }
        }
    }

    /// The table `secondary(on:)` reads agrees with the tokens: text2 is used exactly where it reaches 4.5:1 on every
    /// layer of that background.
    @Test func text2TableMatchesTheTokens() throws {
        for appearance in ContrastPairs.Appearance.allCases {
            let colours = try Self.colours(appearance)
            for backdrop in ContrastPairs.Backdrop.allCases {
                let text2Pairs = Self.backgrounds(backdrop, appearance).map {
                    ContrastPairs.Pair(text: .token("text2"), background: $0, place: backdrop.rawValue)
                }
                let passes = try text2Pairs.allSatisfy { try #require(ContrastPairs.ratio(of: $0, colours: colours)) >= 4.5 }
                let usesText2 = ContrastPairs.secondary(on: backdrop, appearance) == .text2
                #expect(usesText2 == passes, "\(backdrop) \(appearance)")
            }
        }
    }

    @Test func increaseContrastAlwaysUsesText() {
        for backdrop in ContrastPairs.Backdrop.allCases {
            for appearance in ContrastPairs.Appearance.allCases {
                #expect(ContrastPairs.secondary(on: backdrop, appearance, increasedContrast: true) == .text)
            }
        }
    }

    /// No text pair uses text3, and in the sources text3 appears only in non-text marks.
    @Test func text3IsNeverText() throws {
        #expect(!ContrastPairs.pairs.contains { $0.text.token == "text3" })
        let root = ItemIconTests.repo.appendingPathComponent("app/Ununu")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        var uses: [String] = []
        for file in files where !["Palette.swift", "AccessibleStyles.swift"].contains(file.lastPathComponent) {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for line in lines where line.contains("Palette.text3") {
                uses.append("\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        // The map legend swatch's stripes; every other quiet mark goes through Palette.quietMark.
        #expect(uses.allSatisfy { $0.contains("HatchFill") }, "\(uses)")
    }

    /// Quiet marks (text3) are only the map path chevrons, the step row chevron and the empty not-started circle; the
    /// Settings remove x is text2 (Palette.iconButton).
    @Test func quietMarksAreOnlyTheListedOnes() throws {
        let root = ItemIconTests.repo.appendingPathComponent("app/Ununu")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && $0.lastPathComponent != "AccessibleStyles.swift" } ?? []
        var counts: [String: Int] = [:]
        for file in files {
            let uses = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "Palette.quietMark").count - 1
            if uses > 0 { counts[file.lastPathComponent] = uses }
        }
        #expect(counts == ["SpaceMapScreen.swift": 1, "CleanParts.swift": 2])
        let settings = try String(contentsOf: root.appendingPathComponent("Settings/SettingsParts.swift"), encoding: .utf8)
        #expect(settings.contains("Icon(name: .x, size: 16)\n                    .foregroundStyle(Palette.iconButton)"))
        #expect(settings.contains(#".accessibilityLabel("Remove \(path)")"#))
    }

    /// Every custom container that takes the keyboard goes through focusableContainer, so none shows the system focus
    /// ring, and no row or tile draws its own focus outline.
    @Test func containersNeverShowAFocusRing() throws {
        let root = ItemIconTests.repo.appendingPathComponent("app/Ununu")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        var containers: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            if file.lastPathComponent != "AccessibleStyles.swift" {
                #expect(!text.contains(".focusable()"), "\(file.lastPathComponent)")
            }
            #expect(!text.contains(".padding(-"), "\(file.lastPathComponent)")
            if text.contains(".focusableContainer()") { containers.append(file.lastPathComponent) }
        }
        #expect(containers.sorted() == ["CleanableScreen.swift", "LargeFilesScreen.swift", "SpaceMapScreen.swift"])
    }

    /// One source for the selected tile and the selected rows: 1.5 pt at 50%, 2 pt at 100% with Increase Contrast.
    @Test func selectionBorderValues() {
        #expect(SelectionStyle.border(increasedContrast: false) == (1.5, 0.5))
        #expect(SelectionStyle.border(increasedContrast: true) == (2, 1))
    }

    /// The selection border on rows, text at 50%, is a non-text pair over the window and the selected fill.
    @Test func selectionBorderPairIsChecked() {
        let pairs = ContrastPairs.pairs.filter { $0.place.hasPrefix("selection border") }
        #expect(pairs.map(\.place) == ["selection border on window", "selection border on selected fill"])
        #expect(pairs.allSatisfy { $0.nonText && $0.minimum == 3 && $0.text.token == "text" && $0.text.opacity == 0.5 })
        #expect(pairs.allSatisfy { $0.appearances == ContrastPairs.Appearance.allCases })
    }

    @Test func ratioMath() {
        let black: ContrastPairs.RGBA = (0, 0, 0, 1), white: ContrastPairs.RGBA = (1, 1, 1, 1)
        #expect(abs(ContrastPairs.ratio(black, white) - 21) < 0.01)
        #expect(ContrastPairs.parse("rgba(28,31,39,0.06)")?.alpha == 0.06)
        #expect(ContrastPairs.parse("#FFFFFF")?.red == 1)
    }

    private static func backgrounds(_ backdrop: ContrastPairs.Backdrop,
                                    _ appearance: ContrastPairs.Appearance) -> [[ContrastPairs.Layer]] {
        let glows = appearance == .light
        switch backdrop {
        case .window: return [[.token("window")], [.token("raised")]]
        case .sidebar: return [[.token("sidebar")]]
        case .surface: return [[.token("surface")]]
        case .selectedRow: return [[.token("window"), .token("selected")]]
        case .card:
            return [[.token("gradientBase")]] + (glows ? ContrastPairs.cardGlows.map { [.token("gradientBase"), $0] } : [])
        case .gradientWindow:
            return [[.token("gradientWindowBase")]]
                + (glows ? ContrastPairs.windowGlows.map { [.token("gradientWindowBase"), $0] } : [])
        }
    }
}

/// What VoiceOver reads.
@Suite struct AccessibilityTextTests {
    @Test func spokenSizes() {
        #expect(ByteSize(Int64(8_000_000_000)).spoken == "8.0 gigabytes")
        #expect(ByteSize(Int64(1_000_000)).spoken == "1 megabyte")
        #expect(ByteSize(Int64(1_200_000_000_000)).spoken == "1.2 terabytes")
        #expect(ByteSize(Int64(999)).spoken == "0 kilobytes")
    }

    @Test func cleanableRows() {
        #expect(AccessibilityText.cleanableRow(name: "npm cache", tag: "Safe", bytes: 8_000_000_000, state: .checked)
                == "npm cache, Safe, 8.0 gigabytes, selected")
        #expect(AccessibilityText.cleanableRow(name: "Claude VM bundles", tag: "In use", bytes: 2_000_000_000, state: .empty,
                                               held: (.inUse, "Claude is open"))
                == "Claude VM bundles, 2.0 gigabytes, in use, Claude is open")
        #expect(AccessibilityText.cleanableRow(name: "Xcode", tag: "Review first", bytes: 1_000_000, state: .mixed)
                == "Xcode, Review first, 1 megabyte, partly selected")
    }

    @Test func dial() {
        let ready = DialModel(state: .done, usedFraction: 0.8, cleanableStart: 0.7, cleanableFraction: 0.1,
                              scannedFraction: 1, bytes: 42_660_000_000, subtitle: "Ready to free",
                              estimateLine: SizeLabels.estimateLine)
        #expect(AccessibilityText.dial(ready) == "Ready to free, up to 42.6 gigabytes")
        let scanning = DialModel(state: .scanning, usedFraction: 0.8, cleanableStart: 0.8, cleanableFraction: 0,
                                 scannedFraction: 0.5, bytes: 231_400_000_000, subtitle: "Scanned of 410.8 GB used",
                                 ofBytes: 410_800_000_000)
        #expect(AccessibilityText.dial(scanning) == "Scanning, 231.4 of 410.8 gigabytes")
        var early = scanning
        early.bytes = 500_000_000
        #expect(AccessibilityText.dial(early) == "Scanning, 500 megabytes of 410.8 gigabytes")
        let tidy = EdgeStates.tidyDial(usedFraction: 0.8, freeBytes: 83_200_000_000)
        #expect(AccessibilityText.dial(tidy).hasPrefix(EdgeStates.tidyTitle))
        // Measured numbers never say "up to".
        #expect(!SizeLabels.saysUpTo(AccessibilityText.dial(tidy)))
    }

    @Test func mapTiles() {
        #expect(AccessibilityText.mapTile(name: "Developer tools", bytes: 48_200_000_000, cleanableBytes: 12_100_000_000)
                == "Developer tools, 48.2 gigabytes, up to 12.1 gigabytes can be cleaned")
        #expect(AccessibilityText.mapTile(name: "Free", bytes: 83_200_000_000, cleanableBytes: 0) == "Free, 83.2 gigabytes")
        #expect(AccessibilityText.mapTileHint(canDrill: true, selected: true) == "Opens it")
    }

    @Test func listsAndSteps() {
        #expect(AccessibilityText.largeFile(name: "Parallels.pvm", bytes: 64_200_000_000, selected: true)
                == "Parallels.pvm, 64.2 gigabytes, selected")
        #expect(AccessibilityText.step(name: "npm cache", status: StepStatus.label(.done), bytes: 8_000_000_000)
                == "npm cache, Done, 8.0 gigabytes")
        #expect(StepStatus.label(.cancelled) == "Not started")
    }

    @Test func announcements() {
        #expect(AccessibilityText.scanFinished(failed: false, readyToFreeBytes: 42_660_000_000)
                == "Scan finished, up to 42.6 gigabytes can be cleaned")
        #expect(AccessibilityText.cleanFinished(title: "Stopped", freedBytes: 3_000_000_000) == "Stopped, 3.0 gigabytes freed")
    }

    /// Copy rules: no em dashes, no exclamation marks.
    @Test func copyRules() {
        let samples = [
            AccessibilityText.scanFinished(failed: true, readyToFreeBytes: nil),
            AccessibilityText.scanFinished(failed: false, readyToFreeBytes: 0),
            AccessibilityText.putBackFailed(name: "npm cache", reason: "The file is gone."),
            AccessibilityText.mapTileHint(canDrill: true, selected: false),
        ]
        for text in samples {
            #expect(!text.contains("\u{2014}") && !text.contains("!"), "\(text)")
        }
    }
}

/// The keyboard models of the custom lists and the Space map.
@Suite struct KeyboardFocusTests {
    @Test func listMovesAndStopsAtTheEnds() {
        let ids = ["a", "b", "c"]
        #expect(KeyboardFocus.move(nil, by: 1, in: ids) == "a")
        #expect(KeyboardFocus.move(nil, by: -1, in: ids) == "c")
        #expect(KeyboardFocus.move("a", by: 1, in: ids) == "b")
        #expect(KeyboardFocus.move("c", by: 1, in: ids) == "c")
        #expect(KeyboardFocus.move("a", by: -1, in: ids) == "a")
        #expect(KeyboardFocus.move("gone", by: 1, in: ids) == "a")
        #expect(KeyboardFocus.move("a", by: 1, in: [String]()) == nil)
    }

    /// A 2 × 2 grid with a wide tile under it:
    ///  A B
    ///  C D
    ///  E E
    @Test func mapArrowsGoToTheNearestTileThatWay() {
        let tiles: [(id: String, frame: CGRect)] = [
            ("A", CGRect(x: 0, y: 0, width: 100, height: 100)),
            ("B", CGRect(x: 100, y: 0, width: 100, height: 100)),
            ("C", CGRect(x: 0, y: 100, width: 100, height: 100)),
            ("D", CGRect(x: 100, y: 100, width: 100, height: 100)),
            ("E", CGRect(x: 0, y: 200, width: 200, height: 50)),
        ]
        #expect(KeyboardFocus.nearest(from: "A", .right, tiles: tiles) == "B")
        #expect(KeyboardFocus.nearest(from: "A", .down, tiles: tiles) == "C")
        #expect(KeyboardFocus.nearest(from: "D", .left, tiles: tiles) == "C")
        #expect(KeyboardFocus.nearest(from: "D", .up, tiles: tiles) == "B")
        #expect(KeyboardFocus.nearest(from: "C", .down, tiles: tiles) == "E")
        #expect(KeyboardFocus.nearest(from: "E", .up, tiles: tiles) != nil)
        #expect(KeyboardFocus.nearest(from: "A", .up, tiles: tiles) == nil)
        #expect(KeyboardFocus.nearest(from: "B", .right, tiles: tiles) == nil)
        #expect(KeyboardFocus.nearest(from: nil, .right, tiles: tiles) == "A")
    }
}
