// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import SwiftUI
import Testing

/// Step 26c: item tiles show the installed app's icon, else the brand mark, else the category icon.
@Suite("Item icons")
struct ItemIconTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    static func rules() throws -> [[String: Any]] {
        let data = try Data(contentsOf: repo.appendingPathComponent("rules/rules.json"))
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return object?["rules"] as? [[String: Any]] ?? []
    }

    @Test func everyRuleHasAnEntry() throws {
        let ids = try Self.rules().compactMap { $0["id"] as? String }
        #expect(ids.count == 70)
        let missing = ids.filter { RuleIcons.map[$0] == nil }
        #expect(missing.isEmpty, "no icon entry for \(missing)")
        let extra = Set(RuleIcons.map.keys).subtracting(ids)
        #expect(extra.isEmpty, "entries for rules that do not exist: \(extra.sorted())")
    }

    @Test func everySlugIsInBrandMarks() {
        for brand in RuleIcons.brands {
            if case .mark(let slug) = brand { #expect(BrandMarks.all[slug] != nil, "\(slug) is not in BrandMarks") }
        }
    }

    static let catalog = repo.appendingPathComponent("app/Ununu/Resources/Assets.xcassets")

    /// Every imageset name in the asset catalog, in any folder.
    static func imagesets() -> Set<String> {
        let enumerator = FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil)
        var names = Set<String>()
        while let url = enumerator?.nextObject() as? URL {
            if url.pathExtension == "imageset" { names.insert(url.deletingPathExtension().lastPathComponent) }
        }
        return names
    }

    @Test func everyAssetNameExistsInTheCatalog() {
        let names = Self.imagesets()
        let assets = Set(RuleIcons.brands.flatMap(\.assetNames))
        #expect(!assets.isEmpty)
        for asset in assets {
            #expect(names.contains(asset), "\(asset) is not in Assets.xcassets")
            let folder = FileManager.default.enumerator(at: Self.catalog, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.first { $0.lastPathComponent == asset + ".imageset" }
            let files = folder.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
            #expect(files.contains { $0.hasSuffix(".png") || $0.hasSuffix(".svg") }, "\(asset) has no image file")
        }
    }

    @Test func brandSourcesListsEveryMark() throws {
        let text = try String(contentsOf: Self.repo.appendingPathComponent("BRAND-SOURCES.md"), encoding: .utf8)
        for brand in RuleIcons.brands {
            switch brand {
            case .mark(let slug): #expect(text.contains("`\(slug)`"), "\(slug)")
            case .logo(let name): #expect(text.contains("`\(name)`"), "\(name)")
            case .maxon: break
            }
            for asset in brand.assetNames { #expect(text.contains("`\(asset)`"), "\(asset)") }
        }
        for source in ["CC0", "MIT", "official Maxon brand asset",
                       BrandMarks.version, "1.2.21"] {
            #expect(text.contains(source), "\(source)")
        }
    }

    @Test func appEntriesUseTheRulesInUseBundleIds() throws {
        for rule in try Self.rules() {
            guard let id = rule["id"] as? String else { continue }
            let bundleIds = (rule["inUse"] as? [String: Any])?["bundleIds"] as? [String] ?? []
            if case .app(let mapped, _) = RuleIcons.map[id] {
                #expect(mapped == bundleIds, "\(id)")
            } else {
                // A wildcard such as com.jetbrains.* names no single app to take the icon from.
                let onlyWildcards = bundleIds.allSatisfy { $0.hasSuffix(".*") }
                #expect(bundleIds.isEmpty || onlyWildcards || RuleIcons.map[id] == .category, "\(id) has bundle ids but no app entry")
            }
        }
    }

    /// Rules whose brand comes from Iconify or the Maxon mark resolve to that mark when their app is not installed.
    @Test func brandsOutsideSimpleIconsResolveToAMark() {
        #expect(RuleIcons.choice(for: "adobe-media-cache") { _ in false } == .logo("brand-logo-adobe-premiere"))
        #expect(RuleIcons.choice(for: "adobe-camera-raw-cache") { _ in false } == .logo("brand-logo-adobe-lightroom"))
        #expect(RuleIcons.choice(for: "adobe-leftovers") { _ in false } == .logo("brand-logo-adobe-icon"))
        #expect(RuleIcons.choice(for: "redshift-cache") { _ in false } == .maxon)
        #expect(RuleIcons.choice(for: "maxon-leftovers") { _ in false } == .maxon)
        #expect(RuleIcons.choice(for: "slack-cache") { _ in false } == .logo("brand-logo-slack-icon"))
        #expect(RuleIcons.choice(for: "playwright-browsers") { _ in true } == .logo("brand-logo-playwright"))
        for id in ["playwright-browsers", "vscode-caches", "edge-cache", "teams-cache"] {
            #expect(RuleIcons.choice(for: id) { _ in false } != .category, "\(id)")
        }
    }

    /// Maxon red passes 2:1 on both tiles, so the primary mark shows in light and dark.
    @Test func maxonContrast() {
        #expect(MaxonMark.asset(dark: false) == MaxonMark.primary)
        #expect(MaxonMark.asset(dark: true) == MaxonMark.primary)
        #expect(BrandContrast.ratio(MaxonMark.primaryHex, BrandContrast.raisedDark) >= 2)
    }

    @Test func rulesPerSource() {
        var app = 0, brand = 0, category = 0
        for source in RuleIcons.map.values {
            switch source {
            case .app: app += 1
            case .brand: brand += 1
            case .category: category += 1
            }
        }
        #expect(app == 23 && brand == 38 && category == 9, "app \(app), brand \(brand), category \(category)")
    }

    @Test func brandMarksAreValid() {
        #expect(BrandMarks.version == "16.39.0")
        for (slug, mark) in BrandMarks.all {
            #expect(mark.slug == slug)
            #expect(BrandContrast.components(mark.hex) != nil, "\(slug) hex")
            let bounds = SVGPath.parse(mark.path).boundingRect
            #expect(bounds.width > 4 && bounds.height > 4, "\(slug) parsed to \(bounds)")
            #expect(bounds.minX > -0.5 && bounds.minY > -0.5 && bounds.maxX < 24.5 && bounds.maxY < 24.5,
                    "\(slug) outside the 24 grid: \(bounds)")
        }
    }

    // MARK: Order of sources

    @Test func installedAppWinsThenBrandThenCategory() {
        let xcode = RuleIcons.choice(for: "xcode-deriveddata") { _ in true }
        #expect(xcode == .app(["com.apple.dt.Xcode"]))
        let notInstalled = RuleIcons.choice(for: "xcode-deriveddata") { _ in false }
        #expect(notInstalled == .mark(BrandMarks.all["xcode"]!))
        #expect(RuleIcons.choice(for: "npm-cache") { _ in true } == .mark(BrandMarks.all["npm"]!))
        #expect(RuleIcons.choice(for: "old-installers") { _ in true } == .category)
        #expect(RuleIcons.choice(for: "no-such-rule") { _ in true } == .category)
    }

    @Test func bundleIdPatterns() {
        #expect(RuleIcons.matches("com.adobe.Photoshop.2025", pattern: "com.adobe.Photoshop.*"))
        #expect(RuleIcons.matches("com.adobe.Photoshop", pattern: "com.adobe.Photoshop.*"))
        #expect(!RuleIcons.matches("com.adobe.PhotoshopElements", pattern: "com.adobe.Photoshop.*"))
        #expect(RuleIcons.matches("com.figma.Desktop", pattern: "com.figma.Desktop"))
        #expect(!RuleIcons.matches("com.figma.Desktop.helper", pattern: "com.figma.Desktop"))
    }

    // MARK: Contrast

    @Test func contrastTokensMatchTokensJSON() throws {
        let data = try Data(contentsOf: Self.repo.appendingPathComponent("design/tokens.json"))
        let tokens = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let light = tokens?["light"] as? [String: Any], dark = tokens?["dark"] as? [String: Any]
        #expect((light?["raised"] as? String)?.uppercased() == "#" + BrandContrast.raisedLight)
        #expect((dark?["raised"] as? String)?.uppercased() == "#" + BrandContrast.raisedDark)
        #expect((light?["text"] as? String)?.uppercased() == "#" + BrandContrast.textLight)
        #expect((dark?["text"] as? String)?.uppercased() == "#" + BrandContrast.textDark)
    }

    @Test func contrastRatio() {
        #expect(abs(BrandContrast.ratio("000000", "FFFFFF") - 21) < 0.01)
        #expect(abs(BrandContrast.ratio("FFFFFF", "FFFFFF") - 1) < 0.01)
        #expect(abs(BrandContrast.ratio("#777777", "#FFFFFF") - 4.48) < 0.01)
    }

    /// A black brand (Bun): itself in light mode, the text colour in dark mode.
    @Test func blackBrand() {
        #expect(!BrandContrast.usesTextColour("000000", dark: false))
        #expect(BrandContrast.usesTextColour("000000", dark: true))
        #expect(BrandMarks.all["bun"]?.hex == "000000")
    }

    /// A white brand: the text colour in light mode, itself in dark mode.
    @Test func whiteBrand() {
        #expect(BrandContrast.usesTextColour("FFFFFF", dark: false))
        #expect(!BrandContrast.usesTextColour("FFFFFF", dark: true))
    }

    /// A mid-tone brand (Docker #6172FF, npm #CB3837): its own colour on both tiles.
    @Test func midToneBrand() {
        for hex in ["6172FF", "CB3837", "808080"] {
            #expect(!BrandContrast.usesTextColour(hex, dark: false), "\(hex) light")
            #expect(!BrandContrast.usesTextColour(hex, dark: true), "\(hex) dark")
        }
    }

    /// Light brands such as Hugging Face yellow fall under 2:1 on the white tile.
    @Test func lightBrandOnWhiteTile() {
        #expect(BrandContrast.usesTextColour("FFD21E", dark: false))
        #expect(!BrandContrast.usesTextColour("FFD21E", dark: true))
    }

    // MARK: SVG paths

    @Test func parsesMinifiedNumbersAndArcFlags() {
        let square = SVGPath.parse("M0 0h10v10H0z").boundingRect
        #expect(square == CGRect(x: 0, y: 0, width: 10, height: 10))
        let relative = SVGPath.parse("m2 2l4-.5.5.5-4 4z").boundingRect
        #expect(abs(relative.minY - 1.5) < 0.001 && abs(relative.maxX - 6.5) < 0.001)
        // A half circle of radius 5 from (0,5) to (10,5), with the flags written together: "a5 5 0 0110 0".
        let arc = SVGPath.parse("M0 5a5 5 0 0110 0z").boundingRect
        #expect(abs(arc.width - 10) < 0.01 && abs(arc.minY) < 0.05 && abs(arc.maxY - 5) < 0.01)
        let exponent = SVGPath.parse("M1e1 0L0 2.5e0").boundingRect
        #expect(abs(exponent.width - 10) < 0.001 && abs(exponent.height - 2.5) < 0.001)
    }
}
