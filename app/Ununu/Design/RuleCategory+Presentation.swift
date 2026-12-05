// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuRules

/// How each rule category looks everywhere in the app: its name, its icon, and the icon colour of the Overview list
/// and the Cleanable group headers (tokens.json semantic, macOS system colours).
extension RuleCategory {
    var displayName: String {
        switch self {
        case .developer: "Developer"
        case .downloads: "Downloads"
        case .apps: "Apps"
        case .aiTools: "AI tools"
        case .leftovers: "Leftovers"
        case .creative: "Creative"
        case .browsers: "Browsers"
        case .system: "System"
        }
    }

    var icon: IconName {
        switch self {
        case .developer: .code
        case .downloads: .download
        case .apps: .appWindow
        case .aiTools: .sparkles
        case .leftovers: .package
        case .creative: .brush
        case .browsers: .world
        case .system: .deviceDesktop
        }
    }

    var iconColor: Color {
        switch self {
        case .developer: Palette.categoryDeveloper
        case .downloads: Palette.categoryDownloads
        case .apps: Palette.categoryApps
        case .aiTools: Palette.categoryAiTools
        case .leftovers: Palette.categoryLeftovers
        case .creative: Palette.categoryCreative
        case .browsers: Palette.categoryBrowsers
        case .system: Palette.categorySystem
        }
    }
}
