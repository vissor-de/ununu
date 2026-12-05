// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI

/// The right panel (340 wide, a line on its left, padding 32 32 28): the area dot and name, size, cleanable pill, up
/// to 6 child bars in the area colour (lavender for children with cleanable bytes), then See cleanable items and Open
/// in Finder.
struct MapDetailPanel: View {
    let tile: MapTile
    let bars: [MapBar]
    let seeCleanable: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    // A 10 pt dot in the area colour (none for Free).
                    if tile.kind != .free {
                        Circle()
                            .fill(tile.colour.fill)
                            .frame(width: 10, height: 10)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                            .accessibilityHidden(true)
                    }
                    Text(tile.name)
                        .font(.geist(size: 20, weight: .semibold))
                        .tracking(-0.3)
                        .foregroundStyle(Palette.text)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                }
                let size = ByteSize(tile.bytes)
                HStack(alignment: .bottom, spacing: 6) {
                    Text(size.number)
                        .tracking(-2.8)
                        .geist(size: 56, weight: .light, lineHeight: 56)
                    Text(size.unit)
                        .font(.geist(size: 16, weight: .medium))
                        .padding(.bottom, 8)
                }
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                if tile.cleanableBytes > 0 {
                    Text(SizeLabels.canBeCleaned(tile.cleanableBytes))
                        .font(.geist(size: 12, weight: .medium))
                        .foregroundStyle(Palette.onCleanable)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Palette.cleanable, in: Capsule())
                }
                if tile.kind == .free {
                    Text("Space you can use right now.")
                        .font(.geist(size: 14))
                        .foregroundStyle(Palette.secondary())
                }
            }
            if tile.kind != .free && !bars.isEmpty {
                let largest = max(1, bars.map(\.bytes).max() ?? 1)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(bar.name).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                Text(ByteSize(bar.bytes).text).foregroundStyle(Palette.secondary()).fixedSize()
                            }
                            .font(.geist(size: 14))
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Palette.free)
                                    Capsule()
                                        .fill(bar.hasCleanable ? Palette.cleanable : bar.colour.fill)
                                        .frame(width: geometry.size.width * CGFloat(Double(bar.bytes) / Double(largest)))
                                }
                            }
                            .frame(height: 6)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Spacer(minLength: 0)
            if tile.kind != .free {
                VStack(spacing: 8) {
                    if tile.cleanableBytes > 0 {
                        PrimaryButton(title: "See cleanable items", height: 40, horizontalPadding: 18, fontSize: 14,
                                      fillsWidth: true, action: seeCleanable)
                    }
                    if let path = tile.revealPath {
                        SecondaryButton(title: "Show in Finder", height: 40, horizontalPadding: 18, fill: Palette.raised,
                                        fontSize: 14, fillsWidth: true) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                    }
                }
            }
        }
        .padding(.top, 32)
        .padding(.horizontal, 32)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
