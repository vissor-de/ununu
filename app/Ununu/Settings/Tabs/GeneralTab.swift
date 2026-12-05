// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuActions
import UnunuScan

struct GeneralTab: View {
    let settings: SettingsStore
    let history: HistoryController
    @State private var confirmingClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            SettingsControlSection(title: "Appearance", sub: "How Ununu looks") {
                SegmentedControl(selection: Binding(get: { settings.appearance }, set: { settings.appearance = $0 }),
                                 options: AppearanceSetting.allCases.map { ($0, $0.title) })
                    .fixedSize()
            }
            SettingsControlSection(title: "Leave projects alone if changed in the last",
                                   sub: "Cleanable keeps them apart until you clean them anyway") {
                Picker("Leave projects alone if changed in the last",
                       selection: Binding(get: { settings.staleDays }, set: { settings.staleDays = $0 })) {
                    ForEach(SettingsStore.staleDayChoices, id: \.self) { Text("\($0) days").tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            // Hidden until Sparkle is built in (AppFeatures).
            if AppFeatures.appUpdates {
                SettingsControlSection(title: "App updates", sub: "Ununu checks ununu.app for a new version") {
                    Toggle(isOn: Binding(get: { settings.checkAppUpdates }, set: { settings.checkAppUpdates = $0 })) {
                        Text("Check automatically").font(.geist(size: 13)).foregroundStyle(Palette.secondary(on: .gradientWindow))
                    }
                    .toggleStyle(.switch)
                    .fixedSize()
                }
            }
            SettingsControlSection(title: "History", sub: "Ununu keeps your last \(HistoryStore.maxEntries) cleans") {
                SecondaryButton(title: "Clear history", height: 32, horizontalPadding: 14, fill: Palette.raised) {
                    confirmingClear = true
                }
                .disabled(!history.hasHistory)
                .fixedSize()
            }
        }
        .onAppear { history.checkHasHistory() }
        // A native alert; the destructive button is the system's red one.
        .alert("Clear all history?", isPresented: $confirmingClear) {
            Button("Clear history", role: .destructive) {
                Task { await history.clearAll() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Items in the Trash stay there, but Ununu can no longer put them back for you.")
        }
    }
}

// MARK: - Scanning
