// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// The main action: lavender pill, ink text, 44 high, Geist SemiBold 15.
struct PrimaryButton: View {
    let title: String
    var height: CGFloat = 44
    var horizontalPadding: CGFloat = 28
    var fontSize: CGFloat = 15
    /// Stretches to the width it is offered (Space map's panel).
    var fillsWidth = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .oneLineLabel()
                .font(.geist(size: fontSize, weight: .semibold))
                .foregroundStyle(Palette.onCleanable)
                .padding(.horizontal, horizontalPadding)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(height: height)
                .background(Palette.cleanable, in: Capsule())
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(PressFeedback())
        .accessibilityLabel(title)
    }
}

/// A quieter action: pill with a 1 pt line-strong border, 13 pt Medium, an optional icon before or after the title.
/// Defaults are the Open button of Access.html; Overview's Rescan uses 32 high, 14 padding, raised fill and a 15 pt
/// leading icon.
struct SecondaryButton: View {
    enum IconPlacement { case leading, trailing }

    let title: String
    var icon: IconName?
    var iconPlacement: IconPlacement = .trailing
    var iconSize: CGFloat = 14
    var spacing: CGFloat = 6
    var height: CGFloat = 36
    var horizontalPadding: CGFloat = 16
    var fill: Color = Palette.window
    var fontSize: CGFloat = 13
    var accessibilityLabel: String?
    /// Stretches to the width it is offered (Space map's panel).
    var fillsWidth = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            label
        }
        .buttonStyle(PressFeedback())
        .accessibilityLabel(accessibilityLabel ?? title)
    }

    /// The capsule itself, also the label of SecondaryMenu.
    var label: some View {
        HStack(spacing: spacing) {
            if let icon, iconPlacement == .leading { Icon(name: icon, size: iconSize) }
            Text(title)
                .oneLineLabel()
                .font(.geist(size: fontSize, weight: .medium))
            if let icon, iconPlacement == .trailing { Icon(name: icon, size: iconSize) }
        }
        .foregroundStyle(Palette.text)
        .padding(.horizontal, horizontalPadding)
        .frame(maxWidth: fillsWidth ? .infinity : nil)
        .frame(height: height)
        .background(fill, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.lineStrong, lineWidth: 1))
        .contentShape(Capsule())
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A SecondaryButton that opens a native menu of choices, the chosen one checked by the system: 32 high, the title
/// and a Tabler chevron-down.
struct SecondaryMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var fill: Color = Palette.raised

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.title).tag(option.value)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            SecondaryButton(title: title, icon: .chevronDown, iconSize: 14, spacing: 6, height: 32,
                            horizontalPadding: 14, fill: fill, action: {}).label
        }
        .menuStyle(.button)
        .buttonStyle(PressFeedback())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title)
    }
}

/// Plain text action without underline, such as "Scan without it".
struct TextButton: View {
    let title: String
    /// What it sits on: text2 where that reaches 4.5:1, else text (ContrastPairs).
    var backdrop: ContrastPairs.Backdrop = .window
    var fontSize: CGFloat = 14
    /// What VoiceOver says, when the visible title is not enough ("Select all review first items").
    var accessibilityLabel: String?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .oneLineLabel()
                .font(.geist(size: fontSize, weight: .medium))
                .foregroundStyle(Palette.secondary(on: backdrop))
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(PressFeedback())
        .accessibilityLabel(accessibilityLabel ?? title)
    }
}

extension View {
    /// Every button label stays on one line at its full width: it never wraps and never truncates. Layouts make
    /// room for it instead (Cleanable's footer drops its hint and shortens its selection buttons first).
    func oneLineLabel() -> some View {
        lineLimit(1).fixedSize(horizontal: true, vertical: false)
    }
}

/// Dims while pressed (150 ms ease-out). No shadows, no scale.
struct PressFeedback: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
