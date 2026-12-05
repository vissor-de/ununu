// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// Every text colour pair the app draws, as data, so the contrast can be checked against design/tokens.json without
/// a window (UnunuTests/ContrastTests). Pure.
///
/// Rules (design/README.md "Contrast"):
/// - Body text needs 4.5:1, large text (24 pt and up, or 19 pt bold) 3:1, WCAG 2.x with alpha composited over the
///   real background.
/// - text3 is only for non-text elements: icon strokes, lines, tick marks, disabled controls, placeholder text in
///   empty fields. Real text never uses it.
/// - Secondary text is text2 where text2 reaches 4.5:1 on its background, and text where it does not
///   (`secondary(on:_:increasedContrast:)`). Token values never change for this.
enum ContrastPairs {
    enum Appearance: String, CaseIterable, Sendable {
        case light, dark
    }

    /// The backgrounds secondary text sits on.
    enum Backdrop: String, CaseIterable, Sendable {
        /// The main window, and raised fills (both #FFFFFF in light).
        case window
        case sidebar
        /// Notices and command output.
        case surface
        /// A selected or focused row: the `selected` tint over the window.
        case selectedRow
        /// The dial card, the Review card and the Cleaning card: the signature gradient, card variant.
        case card
        /// Onboarding and Settings: the signature gradient, window variant.
        case gradientWindow
    }

    /// The text tokens secondary text can use.
    enum TextToken: String, Sendable {
        case text, text2
    }

    /// Where text2 stays under 4.5:1 (ContrastTests checks this table against the tokens).
    fileprivate static let text2TooLight: Set<String> = [
        "sidebar.light", "surface.light", "selectedRow.light", "card.light", "gradientWindow.light",
    ]

    /// Secondary text on `backdrop`: text2 where it reaches 4.5:1, text where it does not or when the person turned
    /// on Increase Contrast.
    static func secondary(on backdrop: Backdrop, _ appearance: Appearance, increasedContrast: Bool = false) -> TextToken {
        if increasedContrast { return .text }
        return text2TooLight.contains("\(backdrop.rawValue).\(appearance.rawValue)") ? .text : .text2
    }

    // MARK: The pairs

    /// One layer: a token from design/tokens.json at an opacity, or a literal sRGB colour (a gradient glow centre).
    struct Layer: Sendable, CustomStringConvertible {
        var token: String?
        var rgba: (Double, Double, Double, Double)?
        var opacity: Double = 1

        static func token(_ name: String, _ opacity: Double = 1) -> Layer { Layer(token: name, opacity: opacity) }
        static func rgb(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) -> Layer {
            Layer(rgba: (red / 255, green / 255, blue / 255, alpha))
        }
        static let white = rgb(255, 255, 255, 1)

        var description: String {
            if let token { return opacity < 1 ? "\(token) \(Int(opacity * 100))%" : token }
            if let rgba { return String(format: "glow #%02X%02X%02X %d%%", Int(rgba.0 * 255), Int(rgba.1 * 255),
                                        Int(rgba.2 * 255), Int(rgba.3 * 100)) }
            return "?"
        }
    }

    struct Pair: Sendable {
        var text: Layer
        /// Bottom first.
        var background: [Layer]
        var appearances: [Appearance] = Appearance.allCases
        /// 24 pt and up, or 19 pt bold: 3:1 is enough.
        var large = false
        var place: String
        /// An icon that is the only visible part of its control: 3:1 (WCAG 1.4.11).
        var nonText = false

        var minimum: Double { large || nonText ? 3 : 4.5 }
    }

    /// The glow centres of the signature gradient (SignatureGradient.glows), light only: the worst case under text.
    static let cardGlows: [Layer] = [.rgb(209, 235, 250, 0.75), .rgb(140, 147, 248, 0.26), .rgb(255, 176, 135, 0.20)]
    static let windowGlows: [Layer] = [.rgb(209, 235, 250, 0.80), .rgb(140, 147, 248, 0.24), .rgb(255, 176, 135, 0.18)]

    /// Every text pair the app draws today.
    static let pairs: [Pair] = {
        var pairs: [Pair] = []
        func add(_ text: Layer, _ background: [Layer], in appearances: [Appearance] = Appearance.allCases,
                 large: Bool = false, _ place: String) {
            pairs.append(Pair(text: text, background: background, appearances: appearances, large: large, place: place))
        }
        // Primary text everywhere.
        for (background, place) in [([Layer.token("window")], "window"), ([.token("raised")], "raised"),
                                    ([.token("sidebar")], "sidebar"), ([.token("surface")], "surface"),
                                    ([.token("window"), .token("selected")], "selected row"),
                                    ([.token("raised"), .token("selected")], "selected on raised"),
                                    ([.token("gradientBase")], "card"), ([.token("gradientWindowBase")], "gradient window"),
                                    ([.token("dialInner")], "dial centre")] {
            add(.token("text"), background, "text on \(place)")
        }
        for glow in cardGlows { add(.token("text"), [.token("gradientBase"), glow], in: [.light], "text on the card glow") }
        for glow in windowGlows {
            add(.token("text"), [.token("gradientWindowBase"), glow], in: [.light], "text on the window glow")
        }
        // Secondary text, as `secondary(on:)` picks it.
        let backgrounds: [Backdrop: [[Layer]]] = [
            .window: [[.token("window")], [.token("raised")]],
            .sidebar: [[.token("sidebar")]],
            .surface: [[.token("surface")]],
            .selectedRow: [[.token("window"), .token("selected")]],
            .card: [[.token("gradientBase")]] + cardGlows.map { [.token("gradientBase"), $0] },
            .gradientWindow: [[.token("gradientWindowBase")]] + windowGlows.map { [.token("gradientWindowBase"), $0] },
        ]
        for backdrop in Backdrop.allCases {
            for appearance in Appearance.allCases {
                for background in backgrounds[backdrop] ?? [] {
                    // The glows are drawn in light only.
                    if appearance == .dark && background.contains(where: { $0.rgba != nil }) { continue }
                    let token = secondary(on: backdrop, appearance).rawValue
                    add(.token(token), background, in: [appearance],
                        "secondary text on \(backdrop.rawValue) (\(background.map(\.description).joined(separator: " + ")))")
                }
            }
        }
        add(.token("text2"), [.token("dialInner")], "dial subtitle")
        // Filled buttons, the picked category, tags.
        add(.token("onCleanable"), [.token("cleanable")], "primary button, can-be-cleaned pill")
        add(.token("onPick"), [.token("pick")], "picked category name")
        add(.token("pickSub"), [.token("pick")], "picked category size")
        for tag in ["Safe", "Rebuildable", "Review"] {
            add(.token("tag\(tag)Text"), [.token("window"), .token("tag\(tag)Bg")], "\(tag) tag")
            add(.token("tag\(tag)Text"), [.token("window"), .token("selected"), .token("tag\(tag)Bg")],
                "\(tag) tag on a selected row")
        }
        add(.token("text"), [.token("window"), .token("tagInUseBg")], "In use tag")
        add(.token("text"), [.token("window"), .token("selected"), .token("tagInUseBg")], "In use tag on a selected row")
        // Space map tiles: ink on the light fills, white on mapNeutral.
        for fill in ["mapProjects", "mapApps", "mapLibrary", "mapDownloads", "mapFiles", "mapDeveloper", "mapCreative"] {
            add(.token("mapInk"), [.token(fill)], "tile size and name on \(fill)")
        }
        add(.white, [.token("mapNeutral")], "tile size and name on mapNeutral")
        add(.token("mapInk"), [.white], "cleanable pill on a tile")
        // The remove x in Settings › Never touch, the only visible part of its button (Palette.iconButton).
        for background in [[Layer.token("gradientWindowBase")]] + windowGlows.map({ [.token("gradientWindowBase"), $0] }) {
            let glow = background.count > 1
            pairs.append(Pair(text: .token("text2"), background: background,
                              appearances: glow ? [.light] : Appearance.allCases,
                              place: "Settings remove x" + (glow ? " on the window glow" : ""), nonText: true))
        }
        // The selection border on selected rows (SelectionStyle): text at 50%, over the window and over the selected
        // fill. Non-text, 3:1.
        for (background, place) in [([Layer.token("window")], "window"), ([.token("window"), .token("selected")], "selected fill")] {
            pairs.append(Pair(text: .token("text", 0.5), background: background, place: "selection border on \(place)",
                              nonText: true))
        }
        return pairs
    }()

    // MARK: WCAG 2.x

    /// sRGB components 0...1 with alpha.
    typealias RGBA = (red: Double, green: Double, blue: Double, alpha: Double)

    /// "#RRGGBB" or "rgba(r,g,b,a)", as design/tokens.json writes them.
    static func parse(_ value: String) -> RGBA? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#"), trimmed.count == 7, let number = UInt32(trimmed.dropFirst(), radix: 16) {
            return (Double((number >> 16) & 0xFF) / 255, Double((number >> 8) & 0xFF) / 255, Double(number & 0xFF) / 255, 1)
        }
        if trimmed.hasPrefix("rgba("), trimmed.hasSuffix(")") {
            let parts = trimmed.dropFirst(5).dropLast().split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 4 else { return nil }
            return (parts[0] / 255, parts[1] / 255, parts[2] / 255, parts[3])
        }
        return nil
    }

    static func over(_ top: RGBA, _ bottom: RGBA) -> RGBA {
        let alpha = top.alpha
        return (top.red * alpha + bottom.red * (1 - alpha), top.green * alpha + bottom.green * (1 - alpha),
                top.blue * alpha + bottom.blue * (1 - alpha), 1)
    }

    static func luminance(_ colour: RGBA) -> Double {
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(colour.red) + 0.7152 * channel(colour.green) + 0.0722 * channel(colour.blue)
    }

    static func ratio(_ first: RGBA, _ second: RGBA) -> Double {
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The ratio of `pair`, with `colours` one appearance's colours from design/tokens.json (its base and semantic
    /// colours together).
    static func ratio(of pair: Pair, colours: [String: String]) -> Double? {
        func colour(_ layer: Layer) -> RGBA? {
            if let rgba = layer.rgba { return (rgba.0, rgba.1, rgba.2, rgba.3 * layer.opacity) }
            guard let name = layer.token, let value = colours[name],
                  var parsed = parse(value) else { return nil }
            parsed.alpha *= layer.opacity
            return parsed
        }
        var background: RGBA = (1, 1, 1, 1)
        for layer in pair.background {
            guard let next = colour(layer) else { return nil }
            background = over(next, background)
        }
        guard let text = colour(pair.text) else { return nil }
        return ratio(over(text, background), background)
    }
}
