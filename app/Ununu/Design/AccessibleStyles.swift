// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

extension Palette {
    /// Secondary text on `backdrop`: text2 where it reaches 4.5:1, text where it does not, and text with Increase
    /// Contrast on (ContrastPairs). Use it for every secondary line; text3 is never used for text.
    static func secondary(on backdrop: ContrastPairs.Backdrop = .window) -> SecondaryText {
        SecondaryText(backdrop: backdrop)
    }

    /// Error text: text, next to a peach mark where there is one. Peach text is under 3:1 on light backgrounds.
    static let errorText = Palette.text

    /// A quiet non-text mark (the map path chevrons, the step row chevron, the empty not-started step circle): text3,
    /// or text2 with Increase Contrast.
    static let quietMark = QuietMark()

    /// The glyph of an icon-only button whose glyph is all there is to see (the remove x in Settings › Never touch):
    /// text2, or text with Increase Contrast.
    static let iconButton = IconButtonMark()

    /// A line: line, or lineStrong with Increase Contrast.
    static let separator = Separator()
}

/// Resolves to text2 or text from the appearance and the Increase Contrast setting.
struct SecondaryText: ShapeStyle {
    let backdrop: ContrastPairs.Backdrop

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        let token = ContrastPairs.secondary(on: backdrop, environment.colorScheme == .dark ? .dark : .light,
                                            increasedContrast: environment.colorSchemeContrast == .increased)
        return (token == .text ? Palette.text : Palette.text2).resolve(in: environment)
    }
}

struct QuietMark: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        (environment.colorSchemeContrast == .increased ? Palette.text2 : Palette.text3).resolve(in: environment)
    }
}

struct IconButtonMark: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        (environment.colorSchemeContrast == .increased ? Palette.text : Palette.text2).resolve(in: environment)
    }
}

struct Separator: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        (environment.colorSchemeContrast == .increased ? Palette.lineStrong : Palette.line).resolve(in: environment)
    }
}

extension View {
    /// `.contentTransition(.numericText())`, or none with Reduce Motion on (design/README.md "Motion").
    func numericTransition(_ reduceMotion: Bool) -> some View {
        contentTransition(reduceMotion ? .identity : .numericText())
    }
}

extension Palette {
    /// text when `primary`, else secondary text on `backdrop`.
    static func primaryOrSecondary(_ primary: Bool, on backdrop: ContrastPairs.Backdrop = .window) -> AnyShapeStyle {
        primary ? AnyShapeStyle(Palette.text) : AnyShapeStyle(secondary(on: backdrop))
    }
}

/// The placeholder pulse: between full and `low` opacity, 1.2 s each way, ease in out. Off with Reduce Motion, also
/// when the setting is turned on while it runs (design/README.md "Motion").
private struct Pulse: ViewModifier {
    var low: Double = 0.5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(dim ? low : 1)
            .onChange(of: reduceMotion, initial: true) { _, reduce in
                if reduce {
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) { dim = false }
                } else {
                    withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { dim = true }
                }
            }
    }
}

extension View {
    func pulse(low: Double = 0.5) -> some View { modifier(Pulse(low: low)) }
}

/// `.animation(_:value:)` for movement: none with Reduce Motion on.
private struct MotionAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension View {
    func motionAnimation<Value: Equatable>(_ animation: Animation, value: Value) -> some View {
        modifier(MotionAnimation(animation: animation, value: value))
    }
}

extension View {
    /// A custom list, grid or map that takes the keyboard as one control. It never shows the system focus ring: the
    /// row or tile the keyboard is on shows the selection instead, as in Finder. Standard controls inside keep their
    /// own ring, shown when the user moves with Tab (design/README.md "Focus and selection").
    func focusableContainer() -> some View {
        focusable().focusEffectDisabled()
    }
}

/// A polite VoiceOver announcement, for moments that finish or appear. Progress is never announced.
@MainActor
enum Announce {
    static func post(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
