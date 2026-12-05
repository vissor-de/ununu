// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI
import UnunuScan

struct AboutTab: View {
    private var version: String { AppVersion.aboutText() }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Image("UnunuSymbol", bundle: .main)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(49.31 / 35.71, contentMode: .fit)
                .frame(width: 48)
                .foregroundStyle(Palette.text)
                .accessibilityLabel("Ununu")
            Text("Ununu")
                .font(.geist(size: 20, weight: .semibold))
                .foregroundStyle(Palette.text)
                .padding(.top, 16)
            Text(version)
                .font(.geist(size: 13))
                .foregroundStyle(Palette.secondary(on: .gradientWindow))
                .padding(.top, 4)
            Text("A free app by Vissor")
                .font(.geist(size: 14))
                .foregroundStyle(Palette.secondary(on: .gradientWindow))
                .padding(.top, 16)
            HStack(spacing: 20) {
                TextButton(title: "ununu.app", backdrop: .gradientWindow) { NSWorkspace.shared.open(Links.website) }
                if !Links.sourceCode.isEmpty, let url = URL(string: Links.sourceCode) {
                    TextButton(title: "Source code", backdrop: .gradientWindow) { NSWorkspace.shared.open(url) }
                }
            }
            .padding(.top, 16)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Window
