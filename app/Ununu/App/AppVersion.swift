// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// The app's version, always read from the bundle (project.yml sets MARKETING_VERSION and CURRENT_PROJECT_VERSION).
/// Never hard-coded. Pure apart from the default `info`.
enum AppVersion {
    /// CFBundleShortVersionString, such as "1.0.0".
    static func short(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        info?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    /// CFBundleVersion, such as "1".
    static func build(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        info?["CFBundleVersion"] as? String ?? "0"
    }

    /// The sidebar's logo row: "v1.0.0".
    static func sidebarText(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String { "v" + short(info) }

    /// Settings > About: "Version 1.0.0 (1)".
    static func aboutText(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        "Version \(short(info)) (\(build(info)))"
    }
}
