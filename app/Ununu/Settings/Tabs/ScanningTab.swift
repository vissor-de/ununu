// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuActions
import UnunuScan

struct ScanningTab: View {
    let settings: SettingsStore
    private let systemBlue = Color(nsColor: .systemBlue)

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            SettingsListSection(title: "Project folders", sub: "Where Ununu looks for code projects") {
                let folders = settings.projectFolders
                if !folders.isEmpty {
                    SettingsBox(count: folders.count) { index in
                        FolderRow(icon: .folder, iconColor: systemBlue, path: settings.display(folders[index])) {
                            settings.removeProjectFolder(folders[index])
                        }
                    }
                }
                AddFolderButton { chooseFolders { settings.addProjectFolder($0) } }
            }
            SettingsListSection(title: "Never touch", sub: "Never offered for cleaning or listed in Large files") {
                let excluded = settings.excludedFolders
                if excluded.isEmpty {
                    SettingsBox(count: 1) { _ in
                        SettingsRow {
                            Text("Nothing excluded")
                                .font(.geist(size: 14))
                                .foregroundStyle(Palette.secondary(on: .gradientWindow))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                } else {
                    SettingsBox(count: excluded.count) { index in
                        FolderRow(icon: .lock, iconColor: Palette.text2, path: settings.display(excluded[index])) {
                            settings.removeExcludedFolder(excluded[index])
                        }
                    }
                }
                AddFolderButton { chooseFolders { settings.addExcludedFolder($0) } }
            }
        }
    }
}

// MARK: - Rules
