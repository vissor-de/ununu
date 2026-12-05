// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuActions

/// Done (design/source/Done.html): the measured gain with free space before and now, what happened to each step,
/// the regenerate hint, Show history and Done.
struct DoneScreen: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownBytes: Double = 0

    var body: some View {
        if let done = model.done {
            VStack(spacing: 0) {
                SectionHeader(title: done.title)
                CleanBody {
                    CleanCard {
                        Text("Freed")
                            .font(.geist(size: 15))
                            .foregroundStyle(Palette.secondary(on: .card))
                        BigCountingSize(bytes: shownBytes)
                        Text("measured on your disk")
                            .font(.geist(size: 15))
                            .foregroundStyle(Palette.secondary(on: .card))
                    } bottom: {
                        FreeBar(label: "Free before", value: EdgeStates.freeText(done.freeBefore), emphasized: false,
                                segments: done.beforeSegments)
                        FreeBar(label: "Free now", value: EdgeStates.freeText(done.freeNow), emphasized: true,
                                segments: done.nowSegments)
                        if !done.lines.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(done.lines.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .geist(size: 13, lineHeight: 19)
                                        .foregroundStyle(Palette.secondary(on: .card))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                } list: {
                    StepList(title: "What happened", rows: done.steps, final: true)
                }
                CleanBottomBar {
                    Text(done.hint)
                        .font(.geist(size: 14))
                        .foregroundStyle(Palette.secondary())
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    SecondaryButton(title: "Show history", height: 40, horizontalPadding: 18, fill: Palette.raised,
                                    fontSize: 14) {
                        model.closeDone(to: .history)
                    }
                    PrimaryButton(title: "Done", height: 40, horizontalPadding: 24, fontSize: 14) {
                        model.closeDone(to: .overview)
                    }
                }
            }
            .onAppear { countUp(to: done.freedBytes) }
            .onChange(of: done.freedBytes) { _, bytes in countUp(to: bytes) }
        }
    }

    /// Counts up from 0 with the README ease (0.6 s ease out); no count-up with Reduce Motion.
    private func countUp(to bytes: Int64) {
        if reduceMotion {
            shownBytes = Double(bytes)
        } else {
            shownBytes = 0
            withAnimation(.easeOut(duration: 0.6)) { shownBytes = Double(bytes) }
        }
    }
}
