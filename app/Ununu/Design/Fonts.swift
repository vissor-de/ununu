// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import os
import SwiftUI

/// The Geist weights bundled in Resources/Fonts (registered through ATSApplicationFontsPath). Never Geist Mono.
enum GeistWeight: Sendable {
    case light, regular, medium, semibold

    var postScriptName: String {
        switch self {
        case .light: "Geist-Light"
        case .regular: "Geist-Regular"
        case .medium: "Geist-Medium"
        case .semibold: "Geist-SemiBold"
        }
    }
}

extension Font {
    /// Geist at `size` points, always with tabular figures.
    static func geist(size: CGFloat, weight: GeistWeight = .regular) -> Font {
        .custom(weight.postScriptName, size: size).monospacedDigit()
    }
}

extension GeistWeight {
    /// The font's own line height (ascender + descender + leading) at `size`, worked out once per weight and size:
    /// it is asked for on every frame of the dial's count-up and for every map label.
    fileprivate func naturalLineHeight(size: CGFloat) -> CGFloat {
        let key = LineHeightKey(weight: postScriptName, size: size)
        if let known = Self.lineHeights.withLock({ $0[key] }) { return known }
        let height: CGFloat
        if let font = NSFont(name: postScriptName, size: size) {
            height = font.ascender - font.descender + font.leading
        } else {
            height = (size * 1.3).rounded()
        }
        Self.lineHeights.withLock { $0[key] = height }
        return height
    }

    private struct LineHeightKey: Hashable, Sendable {
        var weight: String
        var size: CGFloat
    }

    private static let lineHeights = OSAllocatedUnfairLock(initialState: [LineHeightKey: CGFloat]())
}

extension View {
    /// Geist text with a CSS line height: the difference to the font's own line height goes between lines and half of
    /// it above and below, like CSS half-leading. Also works when the CSS line height is smaller.
    func geist(size: CGFloat, weight: GeistWeight = .regular, lineHeight: CGFloat) -> some View {
        let extra = lineHeight - weight.naturalLineHeight(size: size)
        return self
            .font(.geist(size: size, weight: weight))
            .lineSpacing(max(0, extra))
            .padding(.vertical, extra / 2)
    }
}
