// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuRules

/// "Categories" and its rows, 340 wide (Overview.html). Scanning: six quiet placeholders that pulse, fading out
/// downwards. Finding: each category that finished replaces a placeholder. Done: the real rows, the largest filled.
struct CategoryList: View {
    struct Content: Equatable {
        var rows: [CategoryTotal]
        var placeholders: Int
        /// Done: the first row is filled.
        var filledFirst: Bool
        /// Done with nothing to clean: each row shows the small green check in place of its size.
        var tidy: Bool
    }

    /// Placeholder bar widths by slot, and their opacities, from Overview.html.
    static let barWidths: [CGFloat] = [104, 84, 64, 78, 92, 70]
    static let scanningOpacities: [Double] = [1, 0.82, 0.66, 0.5, 0.36, 0.22]
    fileprivate static let findingOpacities: [Double] = [0.8, 0.6, 0.42, 0.26, 0.16, 0.1]

    let content: Content
    let open: (RuleCategory) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Categories already shown, to stagger the ones that arrive together.
    @State private var shown: Set<RuleCategory> = []

    private enum RowID: Hashable {
        case category(RuleCategory)
        case placeholder(slot: Int)
    }

    var body: some View {
        let arriving = content.rows.map(\.category).filter { !shown.contains($0) }
        VStack(alignment: .leading, spacing: 18) {
            Text("Categories")
                .font(.geist(size: 15, weight: .medium))
                .foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 10) {
                ForEach(Array(content.rows.enumerated()), id: \.element.category) { index, total in
                    CategoryRow(total: total, filled: content.filledFirst && index == 0, tidy: content.tidy) {
                        open(total.category)
                    }
                    .id(RowID.category(total.category))
                    .transition(rowTransition(delay: Double(arriving.firstIndex(of: total.category) ?? 0) * 0.1))
                }
                ForEach(0..<content.placeholders, id: \.self) { order in
                    let slot = content.rows.count + order
                    PlaceholderRow(barWidth: Self.barWidths[slot % Self.barWidths.count],
                                   opacity: placeholderOpacity(order))
                        .id(RowID.placeholder(slot: slot))
                        .transition(.opacity.animation(.easeOut(duration: reduceMotion ? 0.2 : 0.3)))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 340, alignment: .leading)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.3), value: content)
        .onChange(of: content.rows.map(\.category)) { _, categories in shown = Set(categories) }
    }

    private func placeholderOpacity(_ order: Int) -> Double {
        let table = content.rows.isEmpty ? Self.scanningOpacities : Self.findingOpacities
        return table[min(order, table.count - 1)]
    }

    /// Fade and an 8 pt rise over 0.3 s, one after another. Reduce Motion: a 0.2 s cross-fade.
    private func rowTransition(delay: Double) -> AnyTransition {
        if reduceMotion { return .opacity.animation(.easeInOut(duration: 0.2)) }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)).animation(.easeOut(duration: 0.3).delay(delay)),
                           removal: .opacity.animation(.easeOut(duration: 0.2)))
    }
}

private struct CategoryRow: View {
    let total: CategoryTotal
    let filled: Bool
    /// Nothing to clean: a 20 pt green circle with a white check in place of the size.
    var tidy = false
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let size = ByteSize(total.bytes).text
        Button(action: action) {
            HStack(spacing: 14) {
                Icon(name: total.icon, size: 20)
                    .foregroundStyle(filled ? Palette.onPick : total.category.iconColor)
                Text(total.name)
                    .oneLineLabel()
                    .font(.geist(size: 14, weight: .medium))
                    .foregroundStyle(filled ? Palette.onPick : Palette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if tidy {
                    TidyMark(size: .small)
                } else {
                    Text(size)
                        .oneLineLabel()
                        .font(.geist(size: 14))
                        .foregroundStyle(filled ? Palette.pickSub : Palette.text2)
                        .numericTransition(reduceMotion)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 60)
            .background(filled ? Palette.pick : Color.clear, in: shape)
            .overlay(shape.strokeBorder(filled ? Palette.pick : Palette.lineStrong, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(PressFeedback())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tidy ? "\(total.name), nothing to clean" : "\(total.name), \(ByteSize(total.bytes).spoken)")
        .accessibilityHint("Opens Cleanable")
        .accessibilityAddTraits(.isButton)
    }
}

/// A quiet placeholder row: 1 pt line border, a 20 pt square, a bar and a 44 pt bar, pulsing between half and full
/// of its own opacity (1.2 s each way, ease in out). No pulse with Reduce Motion.
struct PlaceholderRow: View {
    let barWidth: CGFloat
    let opacity: Double

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.skeleton).frame(width: 20, height: 20)
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Palette.skeleton).frame(width: barWidth, height: 10)
            Spacer(minLength: 0)
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Palette.skeleton).frame(width: 44, height: 10)
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.separator, lineWidth: 1))
        .opacity(opacity)
        .pulse()
        .accessibilityHidden(true)
    }
}
