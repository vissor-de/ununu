// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// An 18 pt ring: a lavender arc turning on a line-strong circle (r 8, stroke 2.5 on a 22 grid).
struct WaitingRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinning = false

    var body: some View {
        let scale: CGFloat = 18 / 22
        ZStack {
            Circle().stroke(Palette.lineStrong, lineWidth: 2.5 * scale)
            Circle()
                .trim(from: 0, to: 16 / (2 * .pi * 8))
                .stroke(Palette.cleanable, style: StrokeStyle(lineWidth: 2.5 * scale, lineCap: .round))
                .rotationEffect(.degrees(-90 + (spinning ? 360 : 0)))
        }
        .frame(width: 16 * scale, height: 16 * scale)
        .frame(width: 18, height: 18)
        // Turns while Reduce Motion is off, also when the setting changes while it runs.
        .onChange(of: reduceMotion, initial: true) { _, reduce in
            if reduce {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { spinning = false }
            } else {
                withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spinning = true }
            }
        }
        .accessibilityHidden(true)
    }
}
