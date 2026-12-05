// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// The green circle with a white Tabler check (Overview.html, state "tidy"): 56 pt with a 30 pt check at stroke 2.4
/// in the dial and on Cleanable, 20 pt with a 12 pt check at stroke 3 in the category rows. The large one scales in
/// from 0.8 (0.3 s ease out) when it appears; with Reduce Motion it fades in.
struct TidyMark: View {
    enum Size { case large, small }

    var size: Size = .large
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        let diameter: CGFloat = size == .large ? 56 : 20
        Circle()
            .fill(Palette.success)
            .frame(width: diameter, height: diameter)
            .overlay {
                Icon(name: size == .large ? .check : .checkSmall, size: size == .large ? 30 : 12)
                    .foregroundStyle(.white)
            }
            .scaleEffect(size == .small || shown || reduceMotion ? 1 : 0.8)
            .opacity(size == .small || shown ? 1 : 0)
            .onAppear {
                guard size == .large else { return }
                withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.3)) { shown = true }
            }
            .accessibilityHidden(true)
    }
}

/// "Your Mac is tidy" with the free space under it, centred: the large TidyMark, 14 below it the title in 22 Medium,
/// 4 below that the line in 14 text2, and an optional button 20 below.
struct TidyState<Button: View>: View {
    let detail: String
    @ViewBuilder var button: Button

    var body: some View {
        VStack(spacing: 0) {
            TidyMark()
                .padding(.bottom, 14)
            Text(EdgeStates.tidyTitle)
                .tracking(-0.33)
                .geist(size: 22, weight: .medium, lineHeight: 28)
                .foregroundStyle(Palette.text)
            Text(detail)
                .font(.geist(size: 14))
                .foregroundStyle(Palette.secondary())
                .padding(.top, 4)
            if Button.self != EmptyView.self {
                button
                    .padding(.top, 20)
            }
        }
        .multilineTextAlignment(.center)
    }
}

extension TidyState where Button == EmptyView {
    init(detail: String) {
        self.init(detail: detail) { EmptyView() }
    }
}
