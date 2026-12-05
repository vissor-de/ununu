// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// The banner under a screen's header (docs/05 "Empty, edge and error states"): 44 high, radius 12, surface fill,
/// a 1 pt line border, no shadow and no coloured edge. A Tabler icon in text2 (18), the text in 13 text, and an
/// optional TextButton on the right. It takes its place in the layout and pushes the content down.
private struct NoticeRow: View {
    let icon: IconName
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 10) {
            Icon(name: icon, size: 18)
                .foregroundStyle(Palette.secondary(on: .surface))
                .accessibilityHidden(true)
            Text(text)
                .font(.geist(size: 13))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 12)
            if let actionTitle, let action {
                TextButton(title: actionTitle, backdrop: .surface, fontSize: 13, action: action)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Palette.surface, in: shape)
        .overlay(shape.strokeBorder(Palette.separator, lineWidth: 1))
    }
}

extension NoticeRow {
    init(_ notice: Notice, now: Date = Date(), action: @escaping () -> Void) {
        self.init(icon: notice.icon, text: notice.text(now: now), actionTitle: notice.actionTitle, action: action)
    }
}

/// Full-screen empty or error content, centred: a line in 15 Medium, an optional second line in 14 text2, and an
/// optional button 20 below.
struct MessageState<Button: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var button: Button

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.geist(size: 15, weight: .medium))
                .foregroundStyle(Palette.text)
            if let detail {
                Text(detail)
                    .font(.geist(size: 14))
                    .foregroundStyle(Palette.secondary(on: .surface))
                    .padding(.top, 6)
            }
            button
                .padding(.top, 20)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension MessageState where Button == EmptyView {
    init(title: String, detail: String? = nil) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}

/// Fades a notice in and out (0.2 s) as it appears or goes.
struct NoticeSlot: View {
    let notice: Notice?
    /// The screen's content padding.
    var leading: CGFloat = 32
    var trailing: CGFloat = 32
    var top: CGFloat = 28
    let action: (Notice) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let notice {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    NoticeRow(notice, now: context.date) { action(notice) }
                }
                .padding(.top, top)
                .padding(.leading, leading)
                .padding(.trailing, trailing)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: notice)
        // VoiceOver hears a notice when it appears.
        .onChange(of: notice) { old, new in
            guard let new, old != new else { return }
            Announce.post(new.text(now: Date()))
        }
    }
}
