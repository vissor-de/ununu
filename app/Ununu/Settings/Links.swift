// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules
import UnunuScan

/// Every URL the app opens or reads. No other file in the app holds a URL string.
enum Links {
    static let website = url("https://ununu.app")
    /// The source code repository (the About tab's "Source code").
    static let sourceCode = url("https://github.com/vissor-de/ununu")
    /// Where rule updates come from: RulesUpdater's default base URL.
    static let rulesBase = RulesUpdater.defaultBaseURL
    /// Privacy and Security, Full Disk Access (the pane onboarding and the notice open; the value lives with the
    /// access probe).
    static let fullDiskAccessSettings = FullDiskAccess.settingsURL

    /// Every link the app shows the user, for the tests.
    static let shown: [URL] = [website, sourceCode]

    /// A fixed address, so it always parses.
    private static func url(_ address: String) -> URL {
        guard let url = URL(string: address) else { preconditionFailure("invalid URL \(address)") }
        return url
    }
}
