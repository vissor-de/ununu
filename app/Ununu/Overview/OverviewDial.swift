// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

extension TickStyle {
    var color: Color {
        switch tint {
        case .used: Palette.used
        case .cleanable: Palette.cleanable
        case .free: Palette.freeOnGradient
        case .pending: Palette.dialPending
        }
    }
}

/// The Overview dial, 480 × 440 (design/source/Overview.html): 81 ticks of 4 × 22 (radius 2) on a 270° arc of
/// radius 220 around (240, 230), a dashed guide ring (360), an outer disc (316) and an inner disc (260), the number
/// in the inner disc (or, with nothing to clean, the green check and "Your Mac is tidy"), the end dot in done when there
/// is a cleanable part, Empty and Full under the arc ends.
struct OverviewDial: View {
    static let size = CGSize(width: 480, height: 440)
    static let center = CGPoint(x: 240, y: 230)

    let model: DialModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            ticks
            discs
            if model.showsEndDot {
                endDot.transition(.opacity)
            }
            Group {
                if model.tidy { tidy } else { number }
            }
                .frame(width: 260, height: 260)
                .offset(x: Self.center.x - 130, y: Self.center.y - 130)
            endLabel("Empty", centerX: 82)
            endLabel("Full", centerX: 398)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        // Its state in words: "Ready to free, up to 42.6 gigabytes", "Scanning, 231.4 of 410.8 gigabytes". VoiceOver
        // reads it when it reaches the dial, never on every tick.
        .accessibilityLabel(AccessibilityText.dial(model))
    }

    private var ticks: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<DialModel.tickCount, id: \.self) { index in
                let style = model.tick(index, sweep: !reduceMotion)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(style.color)
                    .opacity(style.opacity)
                    .frame(width: 4, height: 22)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: style)
                    .rotationEffect(.degrees(Self.angle(Double(index) / Double(DialModel.tickCount - 1))),
                                    anchor: UnitPoint(x: 0.5, y: 220 / 22))
                    .offset(x: Self.center.x - 2, y: Self.center.y - 220)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .drawingGroup()
    }

    private var discs: some View {
        ZStack {
            Circle()
                .stroke(Palette.dialRing, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(width: 359, height: 359)  // 360 outer edge, 1 pt line centered half a point in
            Circle().fill(Palette.dialOuter)
                .overlay(Circle().strokeBorder(Palette.dialLine, lineWidth: 1))
                .frame(width: 316, height: 316)
            Circle().fill(Palette.dialInner)
                .overlay(Circle().strokeBorder(Palette.dialLine, lineWidth: 1))
                .frame(width: 260, height: 260)
        }
        .frame(width: 360, height: 360)
        .offset(x: Self.center.x - 180, y: Self.center.y - 180)
    }

    /// 8 pt lavender dot on the outer disc, 148 from the center, where cleanable ends.
    private var endDot: some View {
        let radians = Self.angle(model.usedFraction) * .pi / 180
        return Circle()
            .fill(Palette.cleanable)
            .frame(width: 8, height: 8)
            .offset(x: Self.center.x - 4 + 148 * sin(radians), y: Self.center.y - 4 - 148 * cos(radians))
    }

    private var number: some View {
        VStack(spacing: 4) {
            if let line = model.estimateLine {
                Text(line)
                    .font(.geist(size: 14))
                    .foregroundStyle(Palette.secondary())
            }
            CountingSize(bytes: model.bytes)
                .animation(countAnimation, value: model.bytes)
            Text(model.subtitle)
                .font(.geist(size: 14))
                .foregroundStyle(Palette.secondary())
                .multilineTextAlignment(.center)
                .frame(maxWidth: 180)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Nothing to clean: the green check, "Your Mac is tidy" and the free space, in place of the number.
    private var tidy: some View {
        TidyState(detail: model.subtitle)
            .frame(maxWidth: 220)
    }

    /// Ease out, never a jump; the final count in done takes 0.6 s. No count-up with Reduce Motion.
    private var countAnimation: Animation? {
        if reduceMotion { return nil }
        return model.state == .done ? .easeOut(duration: 0.6) : .easeOut(duration: 0.3)
    }

    private func endLabel(_ text: String, centerX: CGFloat) -> some View {
        Text(text)
            .font(.geist(size: 13))
            .foregroundStyle(Palette.secondary(on: .card))
            .frame(width: 80)
            .offset(x: centerX - 40, y: 408)
    }

    /// Degrees from straight up, clockwise: −135 at 0, +135 at 1.
    static func angle(_ fraction: Double) -> Double { -135 + fraction * 270 }
}

/// The dial number: Geist Light 76 (line height 76, −0.05em) with the unit in Medium 16, 10 down and 4 apart.
/// Animatable, so a change counts through the values in between instead of jumping.
private struct CountingSize: View, Animatable {
    var bytes: Double

    nonisolated var animatableData: Double {
        get { bytes }
        set { bytes = newValue }
    }

    var body: some View {
        let size = ByteSize(bytes)
        HStack(alignment: .top, spacing: 0) {
            Text(size.number)
                .tracking(-3.8)
                .geist(size: 76, weight: .light, lineHeight: 76)
            Text(size.unit)
                .font(.geist(size: 16, weight: .medium))
                .padding(.top, 10)
                .padding(.leading, 4)
        }
        .foregroundStyle(Palette.text)
        .lineLimit(1)
        .fixedSize()
    }
}
