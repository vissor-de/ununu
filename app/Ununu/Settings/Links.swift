// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules
import UnunuScan

/// Every URL the app opens or reads.
enum Links {
    static let website: URL = {
        guard let url = URL(string: "https://ununu.app") else { preconditionFailure("invalid website URL") }
        return url
    }()
    /// The source code repository. Empty until it is published; the About tab hides its button until then.
    static let sourceCode = ""
    /// Where rule updates come from: RulesUpdater's default base URL.
    static let rulesBase = RulesUpdater.defaultBaseURL
    /// Privacy and Security, Full Disk Access (the pane onboarding and the notice open; the value lives with the
    /// access probe).
    static let fullDiskAccessSettings = FullDiskAccess.settingsURL
}
