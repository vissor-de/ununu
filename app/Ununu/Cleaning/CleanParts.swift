// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuActions

/// The 420 wide card of Progress.html and Done.html: gradient in light, flat in dark (SignatureGradient .card),
/// radius 24, padding 36 36 32, the top part and the bottom part pushed apart.
struct CleanCard<Top: View, Bottom: View>: View {
    @ViewBuilder var top: Top
    @ViewBuilder var bottom: Bottom

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) { top }
            Spacer(minLength: 32)
            VStack(alignment: .leading, spacing: 22) { bottom }
        }
        .padding(.top, 36)
        .padding(.horizontal, 36)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SignatureGradient(variant: .card).clipShape(shape))
        .overlay(shape.strokeBorder(Palette.gradientBorder, lineWidth: 1))
    }
}

/// The card's number: Geist Light 96 (line height 96, −0.05em), the unit in Medium 20, 12 down and 6 apart.
/// Animatable, so it counts through the values in between instead of jumping.
struct BigCountingSize: View, Animatable {
    var bytes: Double

    nonisolated var animatableData: Double {
        get { bytes }
        set { bytes = newValue }
    }

    var body: some View {
        let size = ByteSize(bytes)
        HStack(alignment: .top, spacing: 0) {
            Text(size.number)
                .tracking(-4.8)
                .geist(size: 96, weight: .light, lineHeight: 96)
            Text(size.unit)
                .font(.geist(size: 20, weight: .medium))
                .padding(.top, 12)
                .padding(.leading, 6)
        }
        .foregroundStyle(Palette.text)
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ByteSize(bytes).text)
    }
}

/// "Progress 44%" over the 40-segment bar, lavender up to the progress.
struct ProgressBar: View {
    let percent: String
    let segments: [ReviewModel.Segment]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Progress").foregroundStyle(Palette.secondary(on: .card))
                Spacer(minLength: 0)
                Text(percent).foregroundStyle(Palette.text).numericTransition(reduceMotion)
            }
            .font(.geist(size: 13))
            HStack(spacing: 2) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(segment == .free ? Palette.freeOnGradient : Palette.cleanable)
                }
            }
            .frame(height: 14)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: segments)
        }
        // A value, not a label, so VoiceOver reads changes only when it reaches the bar, never on every tick.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue(percent)
    }
}

/// "Steps" and "What happened": one 68 high row per step, a line between rows. Command rows open to show the
/// command's output.
struct StepList: View {
    let title: String
    let rows: [CleanStepRow]
    let final: Bool
    @State private var open: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.geist(size: 15, weight: .medium))
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 4)
                .padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    StepRowView(row: row, final: final, isOpen: open.contains(row.index)) {
                        if open.contains(row.index) { open.remove(row.index) } else { open.insert(row.index) }
                    }
                    .overlay(alignment: .top) {
                        if row.index != rows.first?.index { Rectangle().fill(Palette.separator).frame(height: 1) }
                    }
                }
            }
        }
    }
}

private struct StepRowView: View {
    let row: CleanStepRow
    let final: Bool
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lines = row.outputLines
        let opens = row.isCommand && !lines.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            if opens {
                // A button, so the output opens with the keyboard too (Tab, then Space).
                Button(action: toggle) { header(opens: true) }
                    .buttonStyle(.plain)
                    .accessibilityHint(isOpen ? "Hides the command output" : "Shows the command output")
            } else {
                header(opens: false)
            }

            if opens && isOpen {
                // At most 20 lines, so no inner scroll.
                Text(lines.joined(separator: "\n"))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Palette.secondary(on: .surface))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 4)
                    .padding(.bottom, 12)
            }
        }
    }

    private func header(opens: Bool) -> some View {
            HStack(spacing: 16) {
                StatusMark(status: row.status)
                IconTile(rule: row.step.ruleId, icon: row.category, size: 40, radius: 10, iconSize: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(.geist(size: 14, weight: .medium))
                        .foregroundStyle(foreground)
                        .lineLimit(1)
                    Text(final ? row.finalSubLine : row.liveSubLine)
                        .font(.geist(size: 13))
                        .foregroundStyle(Palette.secondary())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(final ? row.finalSubLine : row.liveSubLine)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if opens {
                    Icon(name: .chevronDown, size: 14)
                        .foregroundStyle(Palette.quietMark)
                        .rotationEffect(.degrees(isOpen ? 0 : -90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isOpen)
                        .accessibilityHidden(true)
                }
                Text(ByteSize(row.bytes).text)
                    .font(.geist(size: 15, weight: .medium))
                    .foregroundStyle(foreground)
                    .fixedSize()
            }
            .padding(.horizontal, 4)
            .frame(height: 68)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AccessibilityText.step(name: row.name, status: StepStatus.label(row.status), bytes: row.bytes))
            .accessibilityValue(final ? row.finalSubLine : row.liveSubLine)
    }

    /// Waiting and not started rows are quiet.
    private var foreground: AnyShapeStyle {
        row.status == .waiting || row.status == .cancelled ? AnyShapeStyle(Palette.secondary()) : AnyShapeStyle(Palette.text)
    }
}

/// 24 pt slot: an empty circle (waiting), the turning ring (running), a lavender disc with a check (done), Tabler
/// alert-circle in peach (failed), an empty circle in text3 (not started; a mark, not text).
private struct StatusMark: View {
    let status: StepStatus

    var body: some View {
        Group {
            switch status {
            case .waiting:
                Circle().strokeBorder(Palette.lineStrong, lineWidth: 1.5).frame(width: 18, height: 18)
            case .running:
                WaitingRing()
            case .done:
                ZStack {
                    Circle().fill(Palette.cleanable)
                    TickMark()
                        .stroke(Palette.onCleanable, style: StrokeStyle(lineWidth: 3 * 13 / 24, lineCap: .round, lineJoin: .round))
                        .frame(width: 13, height: 13)
                }
                .frame(width: 22, height: 22)
            case .failed:
                Icon(name: .alertCircle, size: 22).foregroundStyle(Palette.peach)
            case .cancelled:
                Circle().strokeBorder(Palette.quietMark, lineWidth: 1.5).frame(width: 18, height: 18)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityLabel(StepStatus.label(status))
    }
}

/// The two-column body shared by Cleaning and Done: the card (420 wide, at least the visible height) and the list,
/// scrolling together.
struct CleanBody<Card: View, List: View>: View {
    @ViewBuilder var card: Card
    @ViewBuilder var list: List

    var body: some View {
        GeometryReader { viewport in
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 48) {
                    card
                        .frame(width: 420)
                        .frame(minHeight: max(0, viewport.size.height - 64))
                    list
                        .padding(.top, 4)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .padding(.top, 32)
                .padding(.leading, 32)
                .padding(.trailing, 40)
                .padding(.bottom, 32)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// 72 high with a line on top, padding 32 left and 24 right, 12 apart.
struct CleanBottomBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 12) { content }
            .padding(.leading, 32)
            .padding(.trailing, 24)
            .frame(height: 71)
            .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: 1).offset(y: -1) }
            .padding(.top, 1)
    }
}
