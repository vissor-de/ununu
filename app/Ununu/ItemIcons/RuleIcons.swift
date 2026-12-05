// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// What an item tile shows for a rule, in this order:
/// a. the installed app's own icon, from the rule's inUse bundle ids, when one of them is installed;
/// b. the tool's brand mark (see Brand);
/// c. the category's Tabler icon in text2.
/// rules.json is not changed for this: the mapping lives here. Pure.
enum RuleIconSource: Equatable, Sendable {
    /// The app's icon when installed, else the brand `fallback` (if any), else the category icon.
    case app(bundleIds: [String], fallback: Brand?)
    case brand(Brand)
    case category
}

/// A brand mark, by where it comes from (BRAND-SOURCES.md).
enum Brand: Equatable, Sendable {
    /// A Simple Icons slug (BrandMarks): one path in its brand colour, or the text colour under 2:1.
    case mark(String)
    /// An Iconify "logos" SVG, asset brand-logo-<name>: full colour at the mark size, no tint, no contrast rule.
    case logo(String)
    /// The Maxon mark: primary where it passes 2:1 on the tile, else black on light tiles and white on dark ones.
    case maxon

    /// The asset catalog images this brand draws (none for Simple Icons marks).
    var assetNames: [String] {
        switch self {
        case .mark: []
        case .logo(let name): ["brand-logo-" + name]
        case .maxon: [MaxonMark.primary, MaxonMark.black, MaxonMark.white]
        }
    }
}

/// The Maxon mark files (design/brand-marks/maxon-*.svg), and the primary's red.
enum MaxonMark {
    static let primary = "brand-maxon-primary"
    static let black = "brand-maxon-black"
    static let white = "brand-maxon-white"
    static let primaryHex = "D32027"

    /// The asset for the tile: primary when it passes the contrast rule, else black (light) or white (dark).
    static func asset(dark: Bool) -> String {
        BrandContrast.usesTextColour(primaryHex, dark: dark) ? (dark ? white : black) : primary
    }
}

/// What one tile ends up showing.
enum ItemIconChoice: Equatable, Sendable {
    /// The bundle ids to look up (patterns such as "com.adobe.Photoshop.*" included).
    case app([String])
    case mark(BrandMark)
    /// An asset drawn at the mark size, full colour.
    case logo(String)
    case maxon
    case category
}

enum RuleIcons {
    /// Every rule in rules.json. Bundle ids of `.app` entries are the rule's inUse bundle ids. After changing a slug,
    /// run scripts/generate-brand-marks.mjs so BrandMarks has it.
    static let map: [String: RuleIconSource] = [
        // Package managers and build caches
        "npm-cache": .brand(.mark("npm")),
        "pnpm-store": .brand(.mark("pnpm")),
        "pnpm-old-stores": .brand(.mark("pnpm")),
        "pnpm-other-stores": .brand(.mark("pnpm")),
        "yarn-cache": .brand(.mark("yarn")),
        "yarn-berry-cache": .brand(.mark("yarn")),
        "bun-cache": .brand(.mark("bun")),
        "pip-cache": .brand(.mark("python")),
        "uv-cache": .brand(.mark("uv")),
        "cargo-registry-cache": .brand(.mark("rust")),
        "go-build-cache": .brand(.mark("go")),
        "cocoapods-cache": .brand(.mark("cocoapods")),
        "gradle-caches": .brand(.mark("gradle")),
        "homebrew-cache": .brand(.mark("homebrew")),
        "node-gyp-cache": .brand(.mark("nodedotjs")),
        "electron-cache": .brand(.mark("electron")),
        "typescript-cache": .brand(.mark("typescript")),
        "playwright-browsers": .brand(.logo("playwright")),
        "puppeteer-browsers": .brand(.mark("puppeteer")),
        // Old project output
        "stale-node-modules": .brand(.mark("nodedotjs")),
        "stale-next-build": .brand(.mark("nextdotjs")),
        "stale-js-build-caches": .brand(.mark("javascript")),
        "stale-rust-target": .brand(.mark("rust")),
        "stale-gradle-build": .brand(.mark("gradle")),
        "stale-python-venv": .brand(.mark("python")),
        // Apple developer tools
        "xcode-deriveddata": .app(bundleIds: ["com.apple.dt.Xcode"], fallback: .mark("xcode")),
        "xcode-archives": .brand(.mark("xcode")),
        "xcode-device-support": .app(bundleIds: ["com.apple.dt.Xcode"], fallback: .mark("xcode")),
        "coresimulator-caches": .app(bundleIds: ["com.apple.iphonesimulator"], fallback: .mark("xcode")),
        "swiftpm-cache": .brand(.mark("swift")),
        "simulator-runtimes": .brand(.mark("xcode")),
        // Other developer tools
        "vscode-caches": .app(bundleIds: ["com.microsoft.VSCode"],
                              fallback: .logo("visual-studio-code")),
        "cursor-caches": .app(bundleIds: ["com.todesktop.230313mzl4w4u92"], fallback: .mark("cursor")),
        "jetbrains-caches": .brand(.mark("jetbrains")),
        "jetbrains-project-data": .brand(.mark("jetbrains")),
        "docker-data": .brand(.mark("docker")),
        "rustup-toolchains": .brand(.mark("rust")),
        "android-system-images": .brand(.mark("android")),
        "android-emulators": .brand(.mark("android")),
        // AI tools
        "ollama-models": .brand(.mark("ollama")),
        "lmstudio-models": .app(bundleIds: ["ai.elementlabs.lmstudio"], fallback: .mark("lmstudio")),
        "huggingface-cache": .brand(.mark("huggingface")),
        "claude-vm-bundles": .app(bundleIds: ["com.anthropic.claudefordesktop"], fallback: .mark("claude")),
        "ai-app-updater-caches": .category,
        // Creative
        "adobe-media-cache": .app(bundleIds: ["com.adobe.PremierePro.*", "com.adobe.AfterEffects.*", "com.adobe.ame.*",
                                              "com.adobe.Audition.*"], fallback: .logo("adobe-premiere")),
        "adobe-camera-raw-cache": .app(bundleIds: ["com.adobe.Photoshop.*", "com.adobe.LightroomClassicCC7",
                                                   "com.adobe.bridge.*"], fallback: .logo("adobe-lightroom")),
        "davinci-resolve-cache": .app(bundleIds: ["com.blackmagic-design.DaVinciResolve.*",
                                                  "com.blackmagic-design.DaVinciResolve"],
                                      fallback: .mark("davinciresolve")),
        "figma-cache": .app(bundleIds: ["com.figma.Desktop"], fallback: .mark("figma")),
        "redshift-cache": .app(bundleIds: ["net.maxon.cinema4d", "com.maxon.cinema4d"], fallback: .maxon),
        // Browsers
        "chrome-cache": .app(bundleIds: ["com.google.Chrome"], fallback: .mark("googlechrome")),
        "chrome-profile-caches": .app(bundleIds: ["com.google.Chrome"], fallback: .mark("googlechrome")),
        "arc-cache": .app(bundleIds: ["company.thebrowser.Browser"], fallback: .mark("arc")),
        "brave-cache": .app(bundleIds: ["com.brave.Browser"], fallback: .mark("brave")),
        "edge-cache": .app(bundleIds: ["com.microsoft.edgemac"], fallback: .logo("microsoft-edge")),
        "firefox-cache": .app(bundleIds: ["org.mozilla.firefox"], fallback: .mark("firefoxbrowser")),
        "safari-cache": .app(bundleIds: ["com.apple.Safari"], fallback: .mark("safari")),
        // Apps
        "slack-cache": .app(bundleIds: ["com.tinyspeck.slackmacgap"], fallback: .logo("slack-icon")),
        "discord-cache": .app(bundleIds: ["com.hnc.Discord"], fallback: .mark("discord")),
        "spotify-cache": .app(bundleIds: ["com.spotify.client"], fallback: .mark("spotify")),
        "teams-cache": .app(bundleIds: ["com.microsoft.teams2"], fallback: .logo("microsoft-teams")),
        "ios-device-backups": .category,
        // System
        "user-logs": .category,
        "macos-install-data": .category,
        "ios-software-updates": .category,
        // Downloads
        "old-installers": .category,
        "old-archives": .category,
        "large-old-downloads": .category,
        // Leftovers
        "maxon-leftovers": .brand(.maxon),
        "adobe-leftovers": .brand(.logo("adobe-icon")),
        "generic-leftovers": .category,
    ]

    /// Every brand the mapping uses.
    static var brands: [Brand] {
        map.values.compactMap { source in
            switch source {
            case .app(_, let fallback): fallback
            case .brand(let brand): brand
            case .category: nil
            }
        }
    }

    /// What the tile for `ruleId` shows. `installed` says whether one of the bundle ids (patterns included) is an
    /// installed app. An unknown rule or slug falls back to the category icon.
    static func choice(for ruleId: String, installed: ([String]) -> Bool) -> ItemIconChoice {
        switch map[ruleId] ?? .category {
        case .app(let bundleIds, let fallback):
            if installed(bundleIds) { return .app(bundleIds) }
            return fallback.map(choice) ?? .category
        case .brand(let brand):
            return choice(brand)
        case .category:
            return .category
        }
    }

    static func choice(_ brand: Brand) -> ItemIconChoice {
        switch brand {
        case .mark(let slug): BrandMarks.all[slug].map(ItemIconChoice.mark) ?? .category
        case .logo(let name): .logo("brand-logo-" + name)
        case .maxon: .maxon
        }
    }

    /// Whether `bundleId` matches `pattern`: equal, or for "base.*", the base itself or anything under "base.".
    static func matches(_ bundleId: String, pattern: String) -> Bool {
        guard pattern.hasSuffix(".*") else { return bundleId == pattern }
        let base = String(pattern.dropLast(2))
        return bundleId == base || bundleId.hasPrefix(base + ".")
    }
}

/// The contrast rule: a brand colour is drawn on the raised tile only when its contrast ratio against the tile
/// background is at least 2:1 (WCAG relative luminance). Otherwise the mark is drawn in the text colour. Decided
/// per appearance, so a black mark is black in light mode and text-coloured in dark mode. Pure.
enum BrandContrast {
    static let minimum = 2.0

    /// The raised tile background and the text colour, from design/tokens.json (a test keeps them in step).
    static let raisedLight = "FFFFFF"
    static let raisedDark = "2B2A27"
    static let textLight = "1C1F27"
    static let textDark = "F5F4EF"

    static func raised(dark: Bool) -> String { dark ? raisedDark : raisedLight }

    /// Red, green and blue from 0 to 1, from "RRGGBB" with or without "#".
    static func components(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        return (Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    static func luminance(_ hex: String) -> Double {
        guard let (r, g, b) = components(hex) else { return 0 }
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// From 1 to 21.
    static func ratio(_ a: String, _ b: String) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// The mark is drawn in the text colour on this tile.
    static func usesTextColour(_ hex: String, dark: Bool) -> Bool {
        ratio(hex, raised(dark: dark)) < minimum
    }
}
