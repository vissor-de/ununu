// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// Paths as the user reads them: the home folder shown as "~". One source for the home folder in the whole app.
/// Pure.
enum PathDisplay {
    /// The user's home folder, standardized.
    static var home: String { FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path }

    /// "~/Library/Caches/npm" for a path inside `home`, "~" for `home` itself, anything else as it is.
    static func abbreviated(_ path: String, home: String = home) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// The reverse: "~" and "~/..." with `home` put back in.
    static func expanded(_ path: String, home: String = home) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }
}
