// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuActions
import UnunuScan

struct RulesTab: View {
    let rules: RulesInfo

    private var libraryRows: [(String, String)] {
        var rows: [(String, String)] = [
            ("Version", rules.version),
            ("Rules", rules.ruleCount > 0 ? String(rules.ruleCount) : ""),
            ("Last checked", rules.lastChecked.map { DateText.moment($0, now: Date()) } ?? "Never"),
        ]
        // An update that failed to load or verify fell back to the bundled rules: noted only here.
        if let note = rules.fallbackNote { rows.append(("Source", note)) }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            SettingsListSection(title: "Rule library", sub: AppFeatures.ruleUpdates ? "What Ununu knows how to clean"
                                                                                    : "Built into this version of Ununu") {
                let rows = libraryRows
                SettingsBox(count: rows.count) { index in
                    SettingsRow(trailing: 16) {
                        Text(rows[index].0).font(.geist(size: 14)).foregroundStyle(Palette.text)
                        Spacer(minLength: 12)
                        Text(rows[index].1).font(.geist(size: 14)).foregroundStyle(Palette.secondary(on: .gradientWindow))
                    }
                }
            }
            // Hidden while no trusted rules key is compiled in (AppFeatures). Ununu never checks on its own: only
            // Check now does.
            if AppFeatures.ruleUpdates {
                SettingsControlSection(title: "Updates", sub: "New rules from ununu.app, when you check") {
                    SecondaryButton(title: rules.checking ? "Checking" : "Check now", height: 32, horizontalPadding: 14,
                                    fill: Palette.raised) {
                        Task { await rules.checkNow() }
                    }
                    .disabled(rules.checking)
                    .fixedSize()
                } extra: {
                    if let result = rules.resultText {
                        Text(result)
                            .font(.geist(size: 13))
                            .foregroundStyle(Palette.secondary(on: .gradientWindow))
                            .padding(.top, 6)
                    }
                }
            }
        }
        .task { await rules.refresh() }
    }
}

// MARK: - Access
