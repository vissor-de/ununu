// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// The selection border every selected row and Space map tile shares: inside the item's own rounded rectangle, with
/// no gap and no offset, in the text colour of what it marks at 50%, 1.5 pt; with Increase Contrast 2 pt at full
/// strength (design/README.md "Focus and selection"). Nothing changes size or moves when it shows.
enum SelectionStyle {
    static func border(increasedContrast: Bool) -> (width: CGFloat, opacity: Double) {
        increasedContrast ? (2, 1) : (1.5, 0.5)
    }
}

private struct SelectionBorder: ViewModifier {
    let shown: Bool
    let colour: Color
    let cornerRadius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay {
            if shown {
                let border = SelectionStyle.border(increasedContrast: contrast == .increased)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(colour.opacity(border.opacity), lineWidth: border.width)
            }
        }
    }
}

extension View {
    /// The selection border on a selected row or tile whose shape is a continuous rounded rectangle of `cornerRadius`.
    /// `colour` is the text colour on it: Palette.text on rows, the tile's ink or white on the Space map.
    func selectionBorder(_ shown: Bool, colour: Color = Palette.text, cornerRadius: CGFloat) -> some View {
        modifier(SelectionBorder(shown: shown, colour: colour, cornerRadius: cornerRadius))
    }
}
