// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// One tile (Map.html, variant "bold"): filled with its area colour (Free: transparent with a dashed line), the
/// cleanable band at the top with its pill, the size and the name at the bottom in ink or white. What does not fit is
/// left out, never clipped.
struct MapTileView: View {
    let tile: MapTile
    let size: CGSize
    let selected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let style = MapModel.style(for: size)
        let band = MapModel.bandHeight(tileHeight: size.height, bytes: tile.bytes, cleanableBytes: tile.cleanableBytes)
        let inset = MapModel.bandInset
        // The label keeps clear of the pill, under its row (12 + 22) plus 6, when it fits there; else it may reach
        // into the band without its name.
        let clearance = band == nil ? 0 : max(0, 2 * inset + 22 + 6 - style.vertical)
        let inner = CGSize(width: max(0, size.width - 2 * style.horizontal),
                           height: max(0, size.height - 2 * style.vertical))
        ZStack(alignment: .topLeading) {
            if tile.kind == .free {
                shape.strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            } else {
                shape.fill(tile.colour.fill)
            }
            if let band {
                HatchFill(stripe: 5, strong: .white.opacity(0.34), soft: .white.opacity(0.12))
                    .frame(width: max(0, size.width - 2 * inset), height: band)
                    .clipShape(RoundedRectangle(cornerRadius: 14 - inset, style: .continuous))
                    .offset(x: inset, y: inset)
                pill
                    .frame(width: max(0, size.width - 4 * inset), alignment: .trailing)
                    .offset(x: 2 * inset, y: 2 * inset)
            }
            ViewThatFits(in: [.horizontal, .vertical]) {
                if MapModel.showsName(size) {
                    label(style, name: true).padding(.top, clearance)
                }
                label(style, name: false).padding(.top, clearance)
                if clearance > 0 {
                    label(style, name: false)
                }
                Color.clear.frame(width: 0, height: 0)
            }
            .frame(width: inner.width, height: inner.height, alignment: .bottomLeading)
            .offset(x: style.horizontal, y: style.vertical)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        // An inner border on the tile's own shape, so the tile keeps its size and place.
        .selectionBorder(selected, colour: tile.colour.text, cornerRadius: 14)
        .contentShape(shape)
        .help(tile.tooltip)
    }

    /// White with ink text; only the size when "<size> cleanable" does not fit, nothing when neither does.
    private var pill: some View {
        ViewThatFits(in: .horizontal) {
            pillText(MapModel.pillText(tile.cleanableBytes, width: size.width))
            pillText(ByteSize(tile.cleanableBytes).text)
            Color.clear.frame(width: 0, height: 0)
        }
    }

    private func pillText(_ text: String) -> some View {
        Text(text)
            .font(.geist(size: 12, weight: .medium))
            .foregroundStyle(Palette.mapInk)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(.white, in: Capsule())
            .fixedSize()
    }

    @ViewBuilder private func label(_ style: MapModel.TileStyle, name showsName: Bool) -> some View {
        let size = ByteSize(tile.bytes)
        let number = HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(size.number)
                .tracking(-0.04 * style.numberSize)
                .geist(size: style.numberSize, weight: .light, lineHeight: style.numberSize)
            Text(size.unit)
                .font(.geist(size: style.unitSize, weight: .medium))
        }
        .foregroundStyle(tile.colour.text)
        .fixedSize()
        let name = Text(tile.name)
            .font(.geist(size: 13))
            .foregroundStyle(tile.colour.text2)
            .lineLimit(1)
            .fixedSize()
        if style.isRow {
            HStack(alignment: .center, spacing: 10) {
                number
                if showsName { name }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                number
                if showsName { name }
            }
        }
    }
}

extension MapColour {
    /// The tile fill, from the map tokens (design/tokens.json semantic).
    var fill: Color {
        switch self {
        case .neutral: Palette.mapNeutral
        case .developer: Palette.mapDeveloper
        case .projects: Palette.mapProjects
        case .apps: Palette.mapApps
        case .library: Palette.mapLibrary
        case .downloads: Palette.mapDownloads
        case .files: Palette.mapFiles
        case .creative: Palette.mapCreative
        case .free: .clear
        }
    }

    /// The size on the tile: ink or white (Free: the text colour).
    var text: Color {
        if self == .free { return Palette.text }
        return inkText ? Palette.mapInk : .white
    }

    /// The name on the tile: the same ink or white at full strength, since 66% ink and 78% white fall under 4.5:1
    /// (ContrastPairs). Free: text2, which passes on the window.
    var text2: Color {
        if self == .free { return Palette.text2 }
        return text
    }
}

/// Stripes at 135 degrees: `stripe` wide in `strong` over `soft`, repeating every two stripes (Map.html hatching).
struct HatchFill: View {
    let stripe: CGFloat
    let strong: Color
    let soft: Color

    var body: some View {
        ZStack {
            Rectangle().fill(soft)
            HatchStripes(stripe: stripe).fill(strong)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The strong stripes of HatchFill: bands along x + y = c, `stripe` wide measured across them.
private struct HatchStripes: Shape {
    var stripe: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard stripe > 0, rect.width > 0, rect.height > 0 else { return path }
        // Measured along x, a band across the 45 degree lines is stripe × √2 wide.
        let width = stripe * 2.squareRoot()
        let period = 2 * width
        var c = rect.minX + rect.minY - rect.height
        let end = rect.maxX + rect.maxY
        // Start on the pattern's grid, so the stripes stay put while the band grows.
        c = (c / period).rounded(.down) * period
        while c < end {
            path.move(to: CGPoint(x: c - rect.minY, y: rect.minY))
            path.addLine(to: CGPoint(x: c + width - rect.minY, y: rect.minY))
            path.addLine(to: CGPoint(x: c + width - rect.maxY, y: rect.maxY))
            path.addLine(to: CGPoint(x: c - rect.maxY, y: rect.maxY))
            path.closeSubpath()
            c += period
        }
        return path
    }
}
