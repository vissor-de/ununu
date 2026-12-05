// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI
import UnunuActions

/// Review and clean (design/source/Review.html): back button and title, the summary card on the left, the plan
/// grouped by how each item is removed on the right, the Trash switch with Back and Clean at the bottom.
/// Nothing is removed here; Clean hands the plan to AppModel.startClean.
struct ReviewScreen: View {
    let model: AppModel

    var body: some View {
        if var review = model.review {
            let _ = review.emptyTrash = model.emptyTrashAfterwards
            VStack(spacing: 0) {
                header
                GeometryReader { viewport in
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 48) {
                            SummaryCard(review: review)
                                .frame(width: 420)
                                .frame(minHeight: max(0, viewport.size.height - 64))
                            ReviewList(review: review, toggle: model.toggleReviewItem,
                                       selectAll: model.selectAllReview, deselectAll: model.deselectAllReview)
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
                bottomBar(review)
            }
        }
    }

    /// 56 high, padding 20 on both sides, 8 apart: the back button and the title.
    private var header: some View {
        HStack(spacing: 8) {
            Button { model.closeReview() } label: {
                Icon(name: .arrowLeft, size: 18)
                    .foregroundStyle(Palette.secondary())
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(PressFeedback())
            .accessibilityLabel("Back to Cleanable")
            Text("Review and clean")
                .font(.geist(size: 15, weight: .semibold))
                .tracking(-0.15)
                .foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .frame(height: 55)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1).offset(y: 1) }
        .padding(.bottom, 1)
    }

    /// 72 high with a top line: the Trash switch, Back, Clean up to <size>.
    private func bottomBar(_ review: ReviewModel) -> some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { model.emptyTrashAfterwards }, set: { model.emptyTrashAfterwards = $0 })) {
                Text("Empty these from the Trash afterwards")
            }
            .toggleStyle(PillSwitchStyle())
            Spacer(minLength: 0)
            SecondaryButton(title: "Back", height: 40, horizontalPadding: 18, fill: Palette.raised, fontSize: 14) {
                model.closeReview()
            }
            // Escape goes back too.
            .keyboardShortcut(.cancelAction)
            PrimaryButton(title: SizeLabels.cleanButton(review.cleanBytes), height: 40, horizontalPadding: 22, fontSize: 14) {
                model.startClean(plan: review.plan, emptyTrash: model.emptyTrashAfterwards)
            }
            .disabled(!review.canClean)
        }
        .padding(.leading, 32)
        .padding(.trailing, 24)
        .frame(height: 71)
        .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: 1).offset(y: -1) }
        .padding(.top, 1)
    }
}

/// The 420 wide card: gradient in light, flat in dark (SignatureGradient .card), radius 24, padding 36 36 32.
private struct SummaryCard: View {
    let review: ReviewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Ready to clean")
                    .font(.geist(size: 15))
                    .foregroundStyle(Palette.secondary(on: .card))
                VStack(alignment: .leading, spacing: 2) {
                    // An estimate: the "up to" line sits directly above the number.
                    Text(SizeLabels.estimateLine)
                        .font(.geist(size: 14))
                        .foregroundStyle(Palette.secondary(on: .card))
                    bigNumber
                }
                .accessibilityElement(children: .combine)
                let count = review.itemsToClean.count
                Text("\(count) \(count == 1 ? "item" : "items") selected")
                    .font(.geist(size: 15))
                    .foregroundStyle(Palette.secondary(on: .card))
                if let note = review.trashNote {
                    Text(note)
                        .font(.geist(size: 13))
                        .foregroundStyle(Palette.secondary(on: .card))
                }
            }
            Spacer(minLength: 32)
            VStack(alignment: .leading, spacing: 22) {
                FreeBar(label: "Free now", value: EdgeStates.freeText(review.freeNow), emphasized: false,
                        segments: review.nowSegments)
                FreeBar(label: "Free after", value: EdgeStates.freeText(review.freeAfter), emphasized: true,
                        segments: review.afterSegments)
                Text("Your documents, photos and project code are never touched.")
                    .geist(size: 13, lineHeight: 19)
                    .foregroundStyle(Palette.secondary(on: .card))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 36)
        .padding(.horizontal, 36)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SignatureGradient(variant: .card).clipShape(shape))
        .overlay(shape.strokeBorder(Palette.gradientBorder, lineWidth: 1))
    }

    /// Geist Light 96 (line height 96, −0.05em), the unit in Medium 20, 12 down and 6 apart.
    private var bigNumber: some View {
        let size = ByteSize(review.cleanBytes)
        return HStack(alignment: .top, spacing: 0) {
            Text(size.number)
                .tracking(-4.8)
                .geist(size: 96, weight: .light, lineHeight: 96)
                .numericTransition(reduceMotion)
            Text(size.unit)
                .font(.geist(size: 20, weight: .medium))
                .padding(.top, 12)
                .padding(.leading, 6)
        }
        .foregroundStyle(Palette.text)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// "Free now 83.2 GB" over a 40-segment bar, 14 high, 2 apart, radius 2.
struct FreeBar: View {
    let label: String
    let value: String
    let emphasized: Bool
    let segments: [ReviewModel.Segment]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).foregroundStyle(Palette.secondary(on: .card))
                Spacer(minLength: 0)
                Text(value)
                    .font(.geist(size: 13, weight: emphasized ? .semibold : .regular))
                    .foregroundStyle(Palette.text)
            }
            .font(.geist(size: 13))
            HStack(spacing: 2) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color(segment))
                }
            }
            .frame(height: 14)
            .animation(.easeInOut(duration: 0.25), value: segments)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)")
    }

    private func color(_ segment: ReviewModel.Segment) -> Color {
        switch segment {
        case .used: Palette.used
        case .cleanable: Palette.cleanable
        case .free: Palette.freeOnGradient
        }
    }
}

/// The groups: title 15 Medium and a note in 13 text2 on one baseline, rows 60 high with a line between them.
private struct ReviewList: View {
    let review: ReviewModel
    let toggle: (String) -> Void
    let selectAll: (ReviewGroupKind) -> Void
    let deselectAll: (ReviewGroupKind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(review.groups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(group.kind.title)
                            .font(.geist(size: 15, weight: .medium))
                            .foregroundStyle(Palette.text)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 12)
                        if group.kind.hasCheckboxes {
                            selectButtons(group.kind)
                        } else {
                            Text(group.kind.note)
                                .font(.geist(size: 13))
                                .foregroundStyle(Palette.secondary())
                        }
                    }
                    .padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                            ReviewRowView(row: row, ticked: review.tickedReview.contains(row.id),
                                          toggle: { toggle(row.id) })
                                .overlay(alignment: .top) {
                                    if index > 0 { Rectangle().fill(Palette.separator).frame(height: 1) }
                                }
                        }
                    }
                }
            }
        }
    }
}

extension ReviewList {
    /// Select all and Deselect all for a group with checkboxes, in place of its note. Totals, the Free after bar and
    /// the Clean button follow at once, since they are computed from the ticks.
    private func selectButtons(_ kind: ReviewGroupKind) -> some View {
        HStack(spacing: 16) {
            TextButton(title: "Select all", fontSize: 13, accessibilityLabel: kind.selectAllLabel) {
                selectAll(kind)
            }
            .disabled(!review.canSelectAll(in: kind))
            TextButton(title: "Deselect all", fontSize: 13, accessibilityLabel: kind.deselectAllLabel) {
                deselectAll(kind)
            }
            .disabled(!review.canDeselectAll(in: kind))
        }
    }
}

private struct ReviewRowView: View {
    let row: ReviewRow
    let ticked: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            if row.kind == .reviewFirst {
                Checkbox(state: ticked ? .checked : .empty, enabled: true, label: row.name, toggle: toggle)
            }
            IconTile(rule: row.ruleId, icon: row.category, size: 40, radius: 10, iconSize: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(.geist(size: 14, weight: .medium))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                secondLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let command = row.terminalCommand {
                TextButton(title: "Copy command", fontSize: 13) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
            }
            sizeText
        }
        .padding(.horizontal, 4)
        .frame(height: 60)
        // One element with a summary; the checkbox and Copy command stay inside it.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AccessibilityText.historyItem(name: row.name, bytes: row.bytes))
        .accessibilityValue([row.countLine, row.detail.isEmpty ? nil : row.detail].compactMap { $0 }.joined(separator: ", "))
    }

    @ViewBuilder private var secondLine: some View {
        let text = [row.countLine, row.detail.isEmpty ? nil : row.detail].compactMap { $0 }.joined(separator: ", ")
        if row.terminalCommand != nil {
            Text(text)
                .font(.geist(size: 13))
                .foregroundStyle(Palette.secondary())
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(text)
        } else {
            Text(text)
                .font(.geist(size: 13))
                .foregroundStyle(Palette.secondary())
                .lineLimit(1)
                .truncationMode(.tail)
                .help(text)
        }
    }

    /// Admin and skipped rows never count, so their size is quiet; everything else as in Cleanable.
    @ViewBuilder private var sizeText: some View {
        switch row.kind {
        case .adminOnly, .skipped:
            Text(ByteSize(row.bytes).text)
                .font(.geist(size: 15, weight: .medium))
                .foregroundStyle(Palette.secondary())
                .fixedSize()
        default:
            SizeText(bytes: row.bytes)
        }
    }
}

/// The 34 × 20 switch of Review.html: free-colored track with a raised knob when off, lavender with the knob on
/// the right when on. The label sits 10 to the right in 14 text2.
private struct PillSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 10) {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Palette.cleanable : Palette.free)
                    Circle()
                        .fill(Palette.raised)
                        .overlay(Circle().strokeBorder(Palette.lineStrong, lineWidth: 1))
                        .frame(width: 16, height: 16)
                        .padding(2)
                }
                .frame(width: 34, height: 20)
                .motionAnimation(.easeOut(duration: 0.2), value: configuration.isOn)
                configuration.label
                    .oneLineLabel()
                    .font(.geist(size: 14))
                    .foregroundStyle(Palette.secondary())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
