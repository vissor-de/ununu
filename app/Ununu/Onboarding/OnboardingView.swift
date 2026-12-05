// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// First launch: Welcome, then Full Disk Access, on the signature gradient. Fixed at 720 × 640, the traffic lights
/// sit on the gradient. Values from design/source/Welcome.html and Access.html.
struct OnboardingView: View {
    let model: AppModel

    var body: some View {
        ZStack {
            SignatureGradient(variant: .window)
            Group {
                switch model.onboardingStep {
                case .welcome: WelcomeStep(model: model)
                case .fullDiskAccess: FullDiskAccessStep(model: model)
                }
            }
            // 18 pt + the 12 pt traffic-light row, then 40 pt; 72 at the sides, 56 at the bottom.
            .padding(.top, 70)
            .padding(.horizontal, 72)
            .padding(.bottom, 56)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(Palette.text)
        .ignoresSafeArea()
    }
}

/// A two-line headline set line by line: Geist SemiBold 40/46, −0.03em.
struct OnboardingHeadline: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .geist(size: 40, weight: .semibold, lineHeight: 46)
                    .tracking(-1.2)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lines.joined(separator: " "))
        .accessibilityAddTraits(.isHeader)
    }
}

/// The paragraph under a headline: 16/24, text2.
struct OnboardingParagraph: View {
    let text: String
    let maxWidth: CGFloat

    var body: some View {
        Text(text)
            .geist(size: 16, lineHeight: 24)
            .foregroundStyle(Palette.secondary(on: .gradientWindow))
            .frame(maxWidth: maxWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
