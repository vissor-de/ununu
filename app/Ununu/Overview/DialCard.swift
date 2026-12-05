// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// The card on the right (Overview.html): the dial, then in done the legend and "Review and clean" (tidy: the
/// legend and "Nothing to clean right now. Ununu checks again on every scan."), while scanning and finding a hint
/// line in the button's place. 28 apart, centered. Light carries the signature
/// gradient; dark is flat gradientBase with the gradientBorder line. Content keeps its design size and scales
/// down only when the card is smaller (minimum window), so the dial is never clipped.
struct DialCard: View {
    let dial: DialModel
    let metrics: OverviewMetrics?
    /// Scan failed with no cached scan: the reason in plain words, shown as a message state in place of the dial.
    var failure: String?
    var retry: () -> Void = {}
    let review: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Dial 440, gap 28, legend 17, gap 28, button 44.
    static let contentSize = CGSize(width: OverviewDial.size.width, height: 557)
    fileprivate static let minimumInset: CGFloat = 16

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        GeometryReader { proxy in
            let scale = min(1, (proxy.size.width - 2 * Self.minimumInset) / Self.contentSize.width,
                            (proxy.size.height - 2 * Self.minimumInset) / Self.contentSize.height)
            if let failure {
                MessageState(title: EdgeStates.scanFailedTitle, detail: failure) {
                    PrimaryButton(title: "Try again", height: 44, horizontalPadding: 26, fontSize: 14, action: retry)
                }
                .padding(Self.minimumInset)
                .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                content
                    .scaleEffect(max(0.1, scale))
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .background(SignatureGradient(variant: .card).clipShape(shape))
        .overlay(shape.strokeBorder(Palette.gradientBorder, lineWidth: 1))
    }

    private var content: some View {
        VStack(spacing: 28) {
            OverviewDial(model: dial)
            if dial.state == .done {
                if let metrics, metrics.readyToFreeBytes > 0 {
                    Legend(metrics: metrics).transition(.opacity)
                    PrimaryButton(title: "Review and clean", height: 44, horizontalPadding: 26, fontSize: 14, action: review)
                        .transition(.opacity)
                } else if let metrics {
                    // Nothing to clean, or the rules did not load: Used and Free only, no button. Tidy adds the hint
                    // in the button's place.
                    Legend(metrics: metrics, showsCleanable: false).transition(.opacity)
                    if dial.tidy {
                        Text(EdgeStates.tidyHint)
                            .font(.geist(size: 13))
                            .foregroundStyle(Palette.secondary(on: .card))
                            .frame(height: 44)
                            .transition(.opacity)
                    }
                }
            } else {
                Text(dial.state == .scanning ? "A full scan usually takes up to a minute" : "Checking what is in use right now")
                    .font(.geist(size: 13))
                    .foregroundStyle(Palette.secondary(on: .card))
                    .frame(height: 44)
                    .id(dial.state)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.3), value: dial.state)
    }
}

/// Used, Cleanable and Free with 6 × 14 swatches, 28 apart.
private struct Legend: View {
    let metrics: OverviewMetrics
    var showsCleanable = true

    var body: some View {
        HStack(spacing: 28) {
            item(metrics.usedLegend, Palette.used)
            if showsCleanable { item(metrics.cleanableLegend, Palette.cleanable) }
            item(metrics.freeLegend, Palette.freeOnGradient)
        }
        .font(.geist(size: 13))
        .foregroundStyle(Palette.secondary(on: .card))
    }

    private func item(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .frame(width: 6, height: 14)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}
