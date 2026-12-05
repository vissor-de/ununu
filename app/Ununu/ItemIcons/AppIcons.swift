// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit

/// Installed apps' icons for item tiles, looked up by bundle id and cached per bundle id for the app session.
/// Exact ids go through Launch Services (NSWorkspace urlForApplication). Patterns such as "com.adobe.Photoshop.*"
/// cannot, so the first pattern lookup reads the bundle ids of the apps in /Applications (and one folder down, where
/// Adobe and Blackmagic put theirs) and ~/Applications, once per session. `warm()` builds that list off the main
/// thread at launch, so the first screen with a pattern does not wait for it.
@MainActor
final class AppIcons {
    static let shared = AppIcons()

    /// Bundle id or pattern to the app's location, nil when not installed.
    private var locations: [String: URL?] = [:]
    /// Bundle id or pattern to its icon.
    private var icons: [String: NSImage] = [:]
    /// Every app found by the folder scan, for patterns.
    private var scanned: [(bundleId: String, url: URL)]?

    private let workspace = NSWorkspace.shared
    private let folders: [URL]

    init(folders: [URL] = [URL(fileURLWithPath: "/Applications"),
                           FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]) {
        self.folders = folders
    }

    /// Whether any of `bundleIds` (patterns included) is an installed app.
    func isInstalled(_ bundleIds: [String]) -> Bool {
        bundleIds.contains { location($0) != nil }
    }

    /// The icon of the first installed app among `bundleIds`.
    func icon(for bundleIds: [String]) -> NSImage? {
        for id in bundleIds {
            if let icon = icons[id] { return icon }
            guard let url = location(id) else { continue }
            let icon = workspace.icon(forFile: url.path)
            icons[id] = icon
            return icon
        }
        return nil
    }

    private func location(_ id: String) -> URL? {
        if let known = locations[id] { return known }
        let url: URL? = if id.hasSuffix(".*") {
            appIndex().first { RuleIcons.matches($0.bundleId, pattern: id) }?.url
        } else {
            workspace.urlForApplication(withBundleIdentifier: id)
        }
        locations[id] = url
        return url
    }

    /// Reads the app folders on a background thread, unless a lookup already did.
    func warm() async {
        guard scanned == nil else { return }
        let folders = self.folders
        let found = await Task.detached(priority: .utility) { Self.readIndex(folders) }.value
        if scanned == nil { scanned = found }
    }

    private func appIndex() -> [(bundleId: String, url: URL)] {
        if let scanned { return scanned }
        let found = Self.readIndex(folders)
        scanned = found
        return found
    }

    nonisolated private static func readIndex(_ folders: [URL]) -> [(bundleId: String, url: URL)] {
        var found: [(bundleId: String, url: URL)] = []
        let manager = FileManager.default
        func apps(in folder: URL) -> [URL] {
            (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                              options: [.skipsHiddenFiles])) ?? []
        }
        for folder in folders {
            for entry in apps(in: folder) {
                if entry.pathExtension == "app" {
                    if let id = Bundle(url: entry)?.bundleIdentifier { found.append((id, entry)) }
                } else {
                    for inner in apps(in: entry) where inner.pathExtension == "app" {
                        if let id = Bundle(url: inner)?.bundleIdentifier { found.append((id, inner)) }
                    }
                }
            }
        }
        return found
    }
}
