// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Observation

/// The five tabs of the Settings window.
enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general, scanning, rules, access, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .scanning: "Scanning"
        case .rules: "Rules"
        case .access: "Access"
        case .about: "About"
        }
    }

    var icon: IconName {
        switch self {
        case .general: .settings
        case .scanning: .zoomScan
        case .rules: .listCheck
        case .access: .lock
        case .about: .infoCircle
        }
    }
}

enum AppearanceSetting: String, CaseIterable, Sendable {
    case automatic, light, dark

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// Every setting, backed by UserDefaults. The only place the app reads settings from.
///
/// A change to the Scanning tab (project folders, the stale threshold, Never touch) calls `onScanSettingsChanged`, so
/// AppModel marks the scan results stale.
@MainActor
@Observable
final class SettingsStore {
    enum Key {
        static let appearance = "settings.appearance"
        static let checkAppUpdates = "settings.checkAppUpdates"
        static let projectFolders = "settings.projectFolders"
        static let staleDays = "settings.staleDays"
        static let excludedFolders = "settings.excludedFolders"
        static let lastTab = "settings.lastTab"
        static let largeFilesSize = "settings.largeFilesSize"
    }

    /// Searched when the user has not changed the list, if they exist.
    fileprivate static let defaultProjectFolders = ["~/Desktop", "~/Documents", "~/Developer", "~/Projects", "~/Code"]
    /// "Leave projects alone if changed in the last": the choices in days.
    static let staleDayChoices = [3, 7, 14, 30, 60]
    static let defaultStaleDays = 14

    var appearance: AppearanceSetting {
        didSet {
            defaults.set(appearance.rawValue, forKey: Key.appearance)
            onAppearanceChanged?(appearance)
        }
    }

    /// Only stored for now: Sparkle reads it once it is wired in.
    var checkAppUpdates: Bool {
        didSet { defaults.set(checkAppUpdates, forKey: Key.checkAppUpdates) }
    }

    /// Absolute paths.
    private(set) var projectFolders: [String]

    /// The age limit for projects. Cleanable applies a change at once to the last scan's matches, so it does not
    /// ask for a new scan; the next scan reads it too.
    var staleDays: Int {
        didSet {
            guard staleDays != oldValue else { return }
            defaults.set(staleDays, forKey: Key.staleDays)
        }
    }

    /// Absolute paths.
    private(set) var excludedFolders: [String]

    var lastTab: SettingsTab {
        didSet { defaults.set(lastTab.rawValue, forKey: Key.lastTab) }
    }

    /// Large files' size choice for the Large view: 100 MB, 500 MB (default) or 1 GB.
    var largeFilesSize: LargeFilesSize {
        didSet { defaults.set(largeFilesSize.rawValue, forKey: Key.largeFilesSize) }
    }

    @ObservationIgnored var onScanSettingsChanged: (() -> Void)?
    @ObservationIgnored var onAppearanceChanged: ((AppearanceSetting) -> Void)?
    @ObservationIgnored let home: String
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, home: String = PathDisplay.home,
         folderExists: (String) -> Bool = SettingsStore.isFolder) {
        self.defaults = defaults
        self.home = home
        appearance = defaults.string(forKey: Key.appearance).flatMap(AppearanceSetting.init(rawValue:)) ?? .automatic
        checkAppUpdates = defaults.object(forKey: Key.checkAppUpdates) as? Bool ?? true
        let stored = defaults.object(forKey: Key.staleDays) as? Int
        let stale = stored.map(Self.nearestStaleDays) ?? Self.defaultStaleDays
        staleDays = stale
        // A value from an earlier version is moved to the nearest choice once.
        if let stored, stored != stale { defaults.set(stale, forKey: Key.staleDays) }
        lastTab = defaults.string(forKey: Key.lastTab).flatMap(SettingsTab.init(rawValue:)) ?? .general
        largeFilesSize = (defaults.object(forKey: Key.largeFilesSize) as? NSNumber)
            .flatMap { LargeFilesSize(rawValue: $0.int64Value) } ?? .default
        excludedFolders = defaults.stringArray(forKey: Key.excludedFolders) ?? []
        if let stored = defaults.stringArray(forKey: Key.projectFolders) {
            projectFolders = stored
        } else {
            projectFolders = Self.defaultProjectFolders.map { PathDisplay.expanded($0, home: home) }.filter(folderExists)
        }
    }

    /// The choice nearest to `days`, the longer one on a tie (it keeps more projects); the default for 0 or less.
    static func nearestStaleDays(_ days: Int) -> Int {
        guard days > 0 else { return defaultStaleDays }
        return staleDayChoices.min { a, b in
            let da = abs(a - days), db = abs(b - days)
            return da != db ? da < db : a > b
        } ?? defaultStaleDays
    }

    /// The Scanning tab as one value for the scan.
    var scanSettings: ScanSettings {
        ScanSettings(projectRoots: projectFolders, staleDays: staleDays, excludedPaths: excludedFolders)
    }

    // MARK: Folders

    func addProjectFolder(_ path: String) {
        let path = Self.normalize(path)
        guard !projectFolders.contains(path) else { return }
        projectFolders.append(path)
        defaults.set(projectFolders, forKey: Key.projectFolders)
        onScanSettingsChanged?()
    }

    /// Removing the last one is allowed: then no projects are found.
    func removeProjectFolder(_ path: String) {
        guard projectFolders.contains(path) else { return }
        projectFolders.removeAll { $0 == path }
        defaults.set(projectFolders, forKey: Key.projectFolders)
        onScanSettingsChanged?()
    }

    func addExcludedFolder(_ path: String) {
        let path = Self.normalize(path)
        guard !excludedFolders.contains(path) else { return }
        excludedFolders.append(path)
        defaults.set(excludedFolders, forKey: Key.excludedFolders)
        onScanSettingsChanged?()
    }

    func removeExcludedFolder(_ path: String) {
        guard excludedFolders.contains(path) else { return }
        excludedFolders.removeAll { $0 == path }
        defaults.set(excludedFolders, forKey: Key.excludedFolders)
        onScanSettingsChanged?()
    }

    /// "~/Desktop" for a folder in the home folder.
    func display(_ path: String) -> String {
        PathDisplay.abbreviated(path, home: home)
    }

    // MARK: Helpers

    /// Absolute, no trailing slash, no "." or "..".
    fileprivate static func normalize(_ path: String) -> String {
        var path = URL(fileURLWithPath: path).standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    nonisolated static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
