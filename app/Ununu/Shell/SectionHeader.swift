// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// The bar at the top of the main area: 56 high, the section title, an optional status text, actions on the right,
/// a 1 pt line below. Padding 32 left and 20 right, 12 between items (Overview.html).
struct SectionHeader<Actions: View>: View {
    static var height: CGFloat { 56 }
    let title: String
    var status: String?
    /// text2 (text3 is never used for text); errorText for an error ("Scan failed").
    var statusColor: Color = Palette.text2
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.geist(size: 15, weight: .semibold))
                .tracking(-0.15)  // -0.01em
                .foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            if let status {
                Text(status)
                    .font(.geist(size: 13))
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            actions
        }
        .padding(.leading, 32)
        .padding(.trailing, 20)
        .frame(height: Self.height - 1)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Palette.separator).frame(height: 1).offset(y: 1)
        }
        .padding(.bottom, 1)
    }
}

extension SectionHeader where Actions == EmptyView {
    init(title: String, status: String? = nil, statusColor: Color = Palette.text2) {
        self.init(title: title, status: status, statusColor: statusColor) { EmptyView() }
    }
}
