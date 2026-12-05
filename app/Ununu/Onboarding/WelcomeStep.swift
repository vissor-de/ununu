// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

struct WelcomeStep: View {
    let model: AppModel
    @State private var isContinuing = false

    private static let points: [(icon: IconName, text: String)] = [
        (.zoomScan, "Every item explained before anything is removed"),
        (.shieldCheck, "Your files and anything in use stay untouched"),
        (.lock, "Nothing about your files leaves your Mac"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 28) {
                Image("UnunuSymbol", bundle: .main)
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 56, height: 41)
                    .foregroundStyle(Palette.text)
                    .accessibilityLabel("Ununu")
                VStack(alignment: .leading, spacing: 14) {
                    OnboardingHeadline(lines: ["See where your", "space went."])
                    OnboardingParagraph(
                        text: "Ununu scans your Mac, explains every item in plain words and only removes what is safe to remove.",
                        maxWidth: 460)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 16) {
                ForEach(Self.points, id: \.text) { point in
                    HStack(spacing: 14) {
                        Icon(name: point.icon, size: 18)
                            .frame(width: 36, height: 36)
                            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Palette.separator, lineWidth: 1))
                        Text(point.text)
                            .font(.geist(size: 15))
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            Spacer(minLength: 0)

            HStack {
                Text("Free and open source, by Vissor")
                    .font(.geist(size: 13))
                    .foregroundStyle(Palette.secondary(on: .gradientWindow))
                Spacer(minLength: 0)
                PrimaryButton(title: "Continue") {
                    guard !isContinuing else { return }
                    isContinuing = true
                    Task {
                        await model.continueFromWelcome()
                        isContinuing = false
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}
