// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI

/// The pointing-hand cursor while the pointer is over a link or a tile that opens (onHover with NSCursor push and
/// pop, which works on macOS 14). The push is undone when the view goes away or stops being a link while hovered.
private struct PointingHandCursor: ViewModifier {
    var enabled: Bool
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in update(inside && enabled) }
            .onChange(of: enabled) { _, now in if !now { update(false) } }
            .onDisappear { update(false) }
    }

    private func update(_ push: Bool) {
        guard push != pushed else { return }
        if push { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        pushed = push
    }
}

extension View {
    func pointingHandCursor(_ enabled: Bool = true) -> some View {
        modifier(PointingHandCursor(enabled: enabled))
    }
}
