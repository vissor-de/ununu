// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuRules
import UnunuSafety

/// One row, 64 high, radius 14 (Cleanable.html): one rule with all its matches. Checkbox, icon tile, name and
/// sub line, tag, size. The focused row has the selected fill. A click focuses; the checkbox only toggles. A row
/// with nothing to clean (every match in use or kept) is disabled: faded checkbox, text2 text, the tile at half
/// strength, the In use or Kept tag at full, and its real size on disk in text2.
struct CleanableRow: View {
    let row: RuleRow
    let state: CheckState
    let focused: Bool
    let focus: () -> Void
    let toggle: () -> Void
    /// Set on the row of an item included with "Clean anyway": moves it back to the kept group.
    var keepForNow: (() -> Void)? = nil

    var body: some View {
        let dim = row.isDisabled
        HStack(spacing: 14) {
            Checkbox(state: state, enabled: !dim, label: row.name, toggle: toggle)
            IconTile(rule: row.id, icon: row.category, size: 40, radius: 10, iconSize: 20)
                .opacity(dim ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(.geist(size: 14, weight: .medium))
                    .foregroundStyle(dim ? AnyShapeStyle(Palette.secondary(on: backdrop)) : AnyShapeStyle(Palette.text))
                    .lineLimit(1)
                Text(row.subLine())
                    .font(.geist(size: 13))
                    .foregroundStyle(Palette.secondary(on: backdrop))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(CleanableList.tooltip(row.paths))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let keepForNow {
                TextButton(title: "Keep for now", backdrop: backdrop, fontSize: 13, action: keepForNow)
                    .fixedSize()
            }
            TagPill(tag: row.tag)
            SizeText(bytes: row.shownBytes, dimmed: dim, backdrop: backdrop)
                .frame(width: 72, alignment: .trailing)
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .frame(height: 64)
        .background(focused ? Palette.selected : Color.clear,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .selectionBorder(focused, cornerRadius: 14)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture(perform: focus)
        // One element: the summary, the sub line as its value; the default action selects, a second one shows the
        // details.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccessibilityText.cleanableRow(name: row.name, tag: row.tag.rawValue, bytes: row.shownBytes,
                                                           state: state, held: held))
        .accessibilityValue(row.subLine())
        .accessibilityAddTraits(focused ? [.isSelected] : [])
        .accessibilityAction { if !dim { toggle() } }
        .accessibilityAction(named: "Show details", focus)
        .accessibilityActions {
            if let keepForNow { Button("Keep for now", action: keepForNow) }
        }
    }

    private var backdrop: ContrastPairs.Backdrop { focused ? .selectedRow : .window }

    private var held: (kind: HoldKind, reason: String)? {
        guard let hold = row.hold, let reason = row.holdReason else { return nil }
        return (hold, reason)
    }
}

/// 18 pt, radius 5. Checked: text fill with a window-colored tick; mixed: the same with a dash. Empty: 1.5 pt
/// line-strong border. Disabled (in use): empty and at 40%.
struct Checkbox: View {
    let state: CheckState
    let enabled: Bool
    let label: String
    let toggle: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let style = StrokeStyle(lineWidth: 3 * 12 / 24, lineCap: .round, lineJoin: .round)
        Button(action: toggle) {
            ZStack {
                switch state {
                case .checked:
                    shape.fill(Palette.text)
                    TickMark().stroke(Palette.window, style: style).frame(width: 12, height: 12)
                case .mixed:
                    shape.fill(Palette.text)
                    DashMark().stroke(Palette.window, style: style).frame(width: 12, height: 12)
                case .empty:
                    shape.strokeBorder(Palette.lineStrong, lineWidth: 1.5)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel("Select \(label)")
        .accessibilityValue(state == .checked ? "Selected" : state == .mixed ? "Partly selected" : "Not selected")
    }
}

/// Tabler "minus" (M5 12l14 0) on its 24 grid.
private struct DashMark: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 24
        var path = Path()
        path.move(to: CGPoint(x: 5 * s, y: 12 * s))
        path.addLine(to: CGPoint(x: 19 * s, y: 12 * s))
        return path
    }
}

/// Tabler "check" (M5 12l5 5l10 -10) on its 24 grid.
struct TickMark: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 24
        var path = Path()
        path.move(to: CGPoint(x: 5 * s, y: 12 * s))
        path.addLine(to: CGPoint(x: 10 * s, y: 17 * s))
        path.addLine(to: CGPoint(x: 20 * s, y: 7 * s))
        return path
    }
}

/// 22 high, padding 9, radius 11, 12 Medium, colors from the README table.
private struct TagPill: View {
    let tag: CleanableTag

    var body: some View {
        Text(tag.rawValue)
            .font(.geist(size: 12, weight: .medium))
            .foregroundStyle(colors.text)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(colors.background, in: Capsule())
            .fixedSize()
    }

    private var colors: (background: Color, text: Color) {
        switch tag {
        case .safe: (Palette.tagSafeBg, Palette.tagSafeText)
        case .rebuildable: (Palette.tagRebuildableBg, Palette.tagRebuildableText)
        case .reviewFirst: (Palette.tagReviewBg, Palette.tagReviewText)
        // tagInUseText is 4.0:1 on its fill in light, 4.34:1 on a selected row in dark: text instead. Kept looks the
        // same as In use.
        case .inUse, .kept: (Palette.tagInUseBg, Palette.text)
        }
    }
}

/// Cleanable.html: the whole part in text, the decimal part in text2, the unit in text, 15 Medium ("14" ".2" " GB").
/// KB and MB have no decimal part. Dimmed (nothing to clean, the size on disk): all text2.
struct SizeText: View {
    let bytes: Int64
    var dimmed = false
    var backdrop: ContrastPairs.Backdrop = .window

    var body: some View {
        let size = ByteSize(bytes)
        let parts = size.number.split(separator: ".", maxSplits: 1)
        let whole = String(parts.first ?? "")
        let decimal = parts.count > 1 ? "." + parts[1] : ""
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(whole).foregroundStyle(dimmed ? AnyShapeStyle(quiet) : AnyShapeStyle(Palette.text))
            Text(decimal).foregroundStyle(quiet)
            Text(" " + size.unit).foregroundStyle(dimmed ? AnyShapeStyle(quiet) : AnyShapeStyle(Palette.text))
        }
        .font(.geist(size: 15, weight: .medium))
        .lineLimit(1)
        .fixedSize()
    }

    private var quiet: SecondaryText { Palette.secondary(on: backdrop) }
}
