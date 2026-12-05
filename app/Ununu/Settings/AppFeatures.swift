// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import UnunuRules

/// Features that are not built in yet stay out of the interface, so it never promises something it does not do.
enum AppFeatures {
    /// App updates need Sparkle, which is not built in yet. Until then Settings > General shows no App updates
    /// section.
    static let appUpdates = false

    /// Rule updates are only fetched when a trusted public key is compiled in (TrustedKeys.rules). Without one,
    /// Settings > Rules shows no Updates section and the rules are the ones built into the app.
    static var ruleUpdates: Bool { !TrustedKeys.rules.isEmpty }
}
