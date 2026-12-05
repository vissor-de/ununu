// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuActions
import UnunuScan

struct AccessTab: View {
    @State private var status: FullDiskAccessStatus = .unknown
    @State private var watcher = FullDiskAccessWatcher()

    var body: some View {
        let granted = status == .granted
        VStack(alignment: .leading, spacing: 28) {
            SettingsListSection(title: "Full Disk Access", sub: "Lets Ununu see every folder, so sizes are complete") {
                SettingsBox(count: 1) { _ in
                    SettingsRow(trailing: granted ? 16 : 10) {
                        Circle()
                            .fill(granted ? Palette.cleanable : Palette.peach)
                            .frame(width: 8, height: 8)
                        Text(granted ? "Granted" : "Not granted")
                            .font(.geist(size: 14))
                            .foregroundStyle(Palette.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !granted {
                            PrimaryButton(title: "Open System Settings", height: 32, horizontalPadding: 14, fontSize: 13) {
                                watcher.openSettings()
                            }
                            .fixedSize()
                        }
                    }
                }
            }
        }
        .task {
            // Live while this tab is visible: the stream ends when the view goes away.
            for await update in FullDiskAccess.updates() { status = update }
        }
        .onAppear { watcher.start() }
        .onDisappear { watcher.stop() }
    }
}

// MARK: - About
