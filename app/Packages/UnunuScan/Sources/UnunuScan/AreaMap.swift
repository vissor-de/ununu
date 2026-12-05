// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// A path prefix that claims everything below it for an area.
/// "~" means the home folder, "/" means the data root.
public struct AreaRule: Sendable, Equatable {
    public let prefix: String
    public let area: Area

    public init(_ prefix: String, _ area: Area) {
        self.prefix = prefix
        self.area = area
    }
}

/// The path map: plain data, longest matching prefix wins, matched by whole path components.
///
/// Rules that are not prefixes live in `OverviewBuilder`:
/// - home entries starting with "." that no prefix claims go to libraryAndAppData,
/// - folders in /Users other than the home folder and /Users/Shared go to otherUsers,
/// - project folders go to projects,
/// - the rest of the home folder is userFiles, everything else systemAndMacOS.
public enum AreaMap {
    public static let rules: [AreaRule] = [
        // Apps
        AreaRule("/Applications", .apps),
        AreaRule("~/Applications", .apps),

        // Trash and Downloads
        AreaRule("~/.Trash", .trash),
        AreaRule("~/Downloads", .downloads),

        // Developer tools
        AreaRule("~/Library/Developer", .developerTools),
        AreaRule("~/Library/Android", .developerTools),
        AreaRule("~/Library/pnpm", .developerTools),
        AreaRule("~/Library/Caches/Homebrew", .developerTools),
        AreaRule("~/Library/Caches/ms-playwright", .developerTools),
        AreaRule("~/Library/Caches/org.swift.swiftpm", .developerTools),
        AreaRule("~/Library/Caches/CocoaPods", .developerTools),
        AreaRule("~/Library/Caches/pip", .developerTools),
        AreaRule("~/Library/Caches/Yarn", .developerTools),
        AreaRule("~/Library/Containers/com.docker.docker", .developerTools),
        AreaRule("~/.npm", .developerTools),
        AreaRule("~/.pnpm-store", .developerTools),
        AreaRule("~/.yarn", .developerTools),
        AreaRule("~/.bun", .developerTools),
        AreaRule("~/.cargo", .developerTools),
        AreaRule("~/.rustup", .developerTools),
        AreaRule("~/.gradle", .developerTools),
        AreaRule("~/.m2", .developerTools),
        AreaRule("~/.cache", .developerTools),
        AreaRule("~/.docker", .developerTools),
        AreaRule("~/.cocoapods", .developerTools),
        AreaRule("/opt/homebrew", .developerTools),
        AreaRule("/usr/local", .developerTools),
        AreaRule("/Library/Developer", .developerTools),
        // Xcode keeps simulator runtimes here; they are Developer tools, not System.
        AreaRule("/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime", .developerTools),
        AreaRule("/System/Library/AssetsV2/com_apple_MobileAsset_watchOSSimulatorRuntime", .developerTools),
        AreaRule("/System/Library/AssetsV2/com_apple_MobileAsset_tvOSSimulatorRuntime", .developerTools),
        AreaRule("/System/Library/AssetsV2/com_apple_MobileAsset_xrOSSimulatorRuntime", .developerTools),

        // Creative tools
        AreaRule("~/Library/Application Support/Adobe", .creativeTools),
        AreaRule("~/Library/Caches/Adobe", .creativeTools),
        AreaRule("~/Library/Application Support/Maxon", .creativeTools),
        AreaRule("~/Library/Preferences/Maxon", .creativeTools),
        AreaRule("~/Library/Application Support/Redshift", .creativeTools),
        AreaRule("~/Library/Caches/com.redshift3d.redshift", .creativeTools),
        AreaRule("~/Library/Application Support/Blackmagic Design", .creativeTools),
        AreaRule("~/Library/Application Support/Autodesk", .creativeTools),
        AreaRule("~/Library/Application Support/Blender", .creativeTools),
        AreaRule("~/Library/Application Support/Figma", .creativeTools),
        AreaRule("~/Movies/CacheClip", .creativeTools),
        AreaRule("/Library/Application Support/Adobe", .creativeTools),
        AreaRule("/Library/Application Support/Maxon", .creativeTools),
        AreaRule("/Library/Application Support/Redshift", .creativeTools),
        AreaRule("/Library/Application Support/Autodesk", .creativeTools),
        AreaRule("/Library/Application Support/Blackmagic Design", .creativeTools),
        AreaRule("/Users/Shared/Redshift", .creativeTools),

        // Library and app data
        AreaRule("~/Library", .libraryAndAppData),
        AreaRule("/Library", .libraryAndAppData),
    ]

    /// Default project roots below the home folder; only those present in the scan are used.
    public static let defaultProjectRoots = ["~/Desktop", "~/Documents", "~/Developer", "~/Projects", "~/Code"]

    /// Turns "~/x" and "/x" into absolute paths.
    static func resolve(_ prefix: String, home: String, dataRoot: String) -> String {
        if prefix == "~" { return home }
        if prefix.hasPrefix("~/") { return home + prefix.dropFirst(1) }
        if prefix == "/" { return dataRoot }
        return (dataRoot == "/" ? "" : dataRoot) + prefix
    }

    /// True when `path` is `prefix` or lies below it, compared by whole components.
    static func path(_ path: String, isWithin prefix: String) -> Bool {
        path == prefix || (path.hasPrefix(prefix) && path.dropFirst(prefix.count).first == "/")
    }
}
