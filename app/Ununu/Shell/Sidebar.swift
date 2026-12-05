// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// From the top: room for the traffic lights, the Ununu symbol (never with the word), the five sections, and the
/// free-space indicator at the bottom. Sizes from design/source/Overview.html.
struct Sidebar: View {
    static let width: CGFloat = 220
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The system draws the traffic lights here: 2 pt padding and the 12 pt row of the design.
            Color.clear.frame(height: 14)

            // The logo row: the symbol, and the version from the bundle on the right (12 pt, text2).
            HStack(alignment: .center, spacing: 0) {
                Image("UnunuSymbol", bundle: .main)
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 26, height: 19)
                    .foregroundStyle(Palette.text)  // text: #1C1F27 in light, #F5F4EF in dark
                    .accessibilityLabel("Ununu")
                Spacer(minLength: 8)
                Text(AppVersion.sidebarText())
                    .font(.geist(size: 12))
                    .foregroundStyle(Palette.secondary(on: .sidebar))
                    .accessibilityLabel("Version \(AppVersion.short())")
            }
            .padding(.top, 26)
            .padding(.horizontal, 10)

            VStack(spacing: 2) {
                ForEach(AppSection.allCases) { section in
                    SidebarRow(section: section, isSelected: model.section == section) {
                        model.select(section)
                    }
                    // While cleaning the sections stay where they are.
                    .disabled(model.isCleaning)
                    .opacity(model.isCleaning ? 0.4 : 1)
                }
            }
            .padding(.top, 24)

            Spacer(minLength: 16)

            FreeSpaceIndicator(freeSpace: model.freeSpace)
                .padding(.horizontal, 10)
        }
        .padding(.top, 16)
        .padding(.horizontal, 10)
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.sidebar)
    }
}

/// One navigation row: 34 high, radius 10, a 17 pt icon and a 13 pt Geist Medium label.
private struct SidebarRow: View {
    let section: AppSection
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Icon(name: section.icon, size: 17)
                    .foregroundStyle(Palette.primaryOrSecondary(isSelected, on: .sidebar))
                Text(section.title)
                    .oneLineLabel()
                    .font(.geist(size: 13, weight: .medium))
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(isSelected ? Palette.selected : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
