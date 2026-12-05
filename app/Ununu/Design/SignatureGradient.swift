// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// The signature gradient: a base color under three elliptical radial glows (sky at the left, lavender at the top
/// right, peach at the bottom right), drawn like CSS `radial-gradient(W% H% at X% Y%, color 0%, transparent 70%)`.
///
/// Two variants, sizes and positions from design/source: `.window` (Welcome.html, Access.html) and `.card`
/// (Overview.html). Glow colours from the signature gradient in design/tokens.md: sky #D1EBFA, lavender #8C93F8,
/// peach #FFB087.
/// Light only: in dark both are the flat base color (gradientWindowBase #1F1E1D, gradientBase #242321).
struct SignatureGradient: View {
    enum Variant: Sendable {
        case window, card
    }

    /// One CSS radial glow. Sizes and centers are fractions of the view.
    struct Glow: Sendable {
        var width: CGFloat
        var height: CGFloat
        var center: UnitPoint
        var red: Double, green: Double, blue: Double, alpha: Double

        var color: Color { Color(.sRGB, red: red / 255, green: green / 255, blue: blue / 255, opacity: alpha) }
    }

    var variant: Variant = .window
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let glows = Self.glows(variant, dark: colorScheme == .dark)
        Canvas { context, size in
            // CSS paints the first gradient on top.
            for glow in glows.reversed() {
                var layer = context
                layer.translateBy(x: glow.center.x * size.width, y: glow.center.y * size.height)
                layer.scaleBy(x: max(glow.width * size.width, 0.001), y: max(glow.height * size.height, 0.001))
                let gradient = Gradient(stops: [
                    .init(color: glow.color, location: 0),
                    .init(color: glow.color.opacity(0), location: 0.7),
                    .init(color: glow.color.opacity(0), location: 1),
                ])
                // The unit circle, scaled to the ellipse; far enough out to cover the view.
                let reach = 1 / max(min(glow.width, glow.height), 0.01) * 2
                layer.fill(Path(CGRect(x: -reach, y: -reach, width: 2 * reach, height: 2 * reach)),
                           with: .radialGradient(gradient, center: .zero, startRadius: 0, endRadius: 1))
            }
        }
        .background(variant == .window ? Palette.gradientWindowBase : Palette.gradientBase)
        .accessibilityHidden(true)
    }

    static func glows(_ variant: Variant, dark: Bool) -> [Glow] {
        switch (variant, dark) {
        case (.window, false):
            [Glow(width: 0.55, height: 0.60, center: UnitPoint(x: 0, y: 0.40), red: 209, green: 235, blue: 250, alpha: 0.80),
             Glow(width: 0.50, height: 0.55, center: UnitPoint(x: 1, y: 0), red: 140, green: 147, blue: 248, alpha: 0.24),
             Glow(width: 0.40, height: 0.45, center: UnitPoint(x: 1, y: 1), red: 255, green: 176, blue: 135, alpha: 0.18)]
        case (.card, false):
            [Glow(width: 0.42, height: 0.62, center: UnitPoint(x: 0, y: 0.50), red: 209, green: 235, blue: 250, alpha: 0.75),
             Glow(width: 0.36, height: 0.52, center: UnitPoint(x: 0.96, y: 0), red: 140, green: 147, blue: 248, alpha: 0.26),
             Glow(width: 0.28, height: 0.40, center: UnitPoint(x: 1, y: 1), red: 255, green: 176, blue: 135, alpha: 0.20)]
        case (_, true):
            // Dark mode never uses the signature gradient: flat base color (README "Dark mode surfaces").
            []
        }
    }
}
