// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuRules

/// The raised item tile with a 1 pt line border (Cleanable.html, Review.html, Progress.html, Done.html,
/// History.html): 40 pt with a 20 pt mark in lists, 56 pt with a 28 pt mark in the detail panel. It shows, in order,
/// the installed app's icon (filling the tile inside its border, no tint), the tool's brand mark (a Simple Icons
/// mark in its brand colour, or in the text colour where that is under 2:1 against the tile; an Iconify logo in full
/// colour; the Maxon mark), or the category's Tabler icon in text2. See RuleIcons.
struct IconTile: View {
    /// The rule whose items the tile stands for; nil shows the category icon.
    var rule: String?
    let icon: RuleCategory
    let size: CGFloat
    let radius: CGFloat
    let iconSize: CGFloat

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .frame(width: size, height: size)
            .background(Palette.raised, in: shape)
            .overlay(shape.strokeBorder(Palette.separator, lineWidth: 1))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch choice {
        case .app(let bundleIds):
            if let image = AppIcons.shared.icon(for: bundleIds) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size - 2, height: size - 2)
            } else {
                categoryIcon
            }
        case .mark(let mark):
            BrandMarkShape(mark)
                .fill(markColour(mark))
                .frame(width: iconSize, height: iconSize)
        case .logo(let asset):
            assetImage(asset)
                .frame(width: iconSize, height: iconSize)
        case .maxon:
            assetImage(MaxonMark.asset(dark: scheme == .dark))
                .frame(width: iconSize, height: iconSize)
        case .category:
            categoryIcon
        }
    }

    private func assetImage(_ name: String) -> some View {
        Image(name, bundle: .main)
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
    }

    private var choice: ItemIconChoice {
        guard let rule else { return .category }
        return RuleIcons.choice(for: rule) { AppIcons.shared.isInstalled($0) }
    }

    private var categoryIcon: some View {
        Icon(name: icon.icon, size: iconSize)
            .foregroundStyle(Palette.secondary())
    }

    private func markColour(_ mark: BrandMark) -> Color {
        if BrandContrast.usesTextColour(mark.hex, dark: scheme == .dark) { return Palette.text }
        guard let (r, g, b) = BrandContrast.components(mark.hex) else { return Palette.text }
        return Color(.sRGB, red: r, green: g, blue: b)
    }
}
