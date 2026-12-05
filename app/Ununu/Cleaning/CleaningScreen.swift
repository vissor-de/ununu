// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuActions

/// Cleaning (design/source/Progress.html): the card with what is freed so far and the progress, the steps in run
/// order, the step count and Stop at the bottom.
struct CleaningScreen: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let cleaning = model.cleaning {
            VStack(spacing: 0) {
                SectionHeader(title: "Cleaning")
                CleanBody {
                    CleanCard {
                        Text("Cleaning")
                            .font(.geist(size: 15))
                            .foregroundStyle(Palette.secondary(on: .card))
                        BigCountingSize(bytes: Double(cleaning.freedBytes))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: cleaning.freedBytes)
                        Text(SizeLabels.cleaningProgress(cleaning.totalBytes))
                            .font(.geist(size: 15))
                            .foregroundStyle(Palette.secondary(on: .card))
                    } bottom: {
                        ProgressBar(percent: cleaning.percentText, segments: cleaning.segments)
                        Text(cleaning.note)
                            .geist(size: 13, lineHeight: 19)
                            .foregroundStyle(Palette.secondary(on: .card))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } list: {
                    StepList(title: "Steps", rows: cleaning.steps, final: false)
                }
                CleanBottomBar {
                    Text(cleaning.stepText)
                        .font(.geist(size: 14))
                        .foregroundStyle(Palette.secondary())
                    Spacer(minLength: 0)
                    SecondaryButton(title: cleaning.stopTitle, height: 40, horizontalPadding: 18, fill: Palette.raised,
                                    fontSize: 14) {
                        model.stopClean()
                    }
                    .disabled(!cleaning.canStop)
                }
            }
        }
    }
}
