// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// Human names for simulator runtime folders on the Space map: "iOS 27.2 simulator", "watchOS 11.0 simulator".
/// The real path stays in the tooltip and Show in Finder.
///
/// A runtime folder is a `*.asset` folder under a MobileAsset simulator runtime folder (such as
/// /System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime/<hash>.asset), a `*.simruntime` bundle under
/// CoreSimulator, or a mounted runtime under /Library/Developer/CoreSimulator/Volumes. Its name comes from its own
/// Info.plist (platform and version), else from `xcrun simctl runtime list -j` (run once per scan, 5 s at most), else
/// "Simulator runtime". Pure apart from `readInfo` and `runSimctl`.
enum SimulatorNames {
    static let fallback = "Simulator runtime"

    /// One runtime from `xcrun simctl runtime list -j`.
    struct Runtime: Equatable, Sendable {
        var platform: String
        var version: String
        var build: String?
        /// Every path the entry mentions (the disk image, its mount, the bundle).
        var paths: [String]

        var name: String { "\(platform) \(version) simulator" }
    }

    // MARK: Which folders

    static func isRuntimeFolder(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        let parent = (path as NSString).deletingLastPathComponent
        let parentName = (parent as NSString).lastPathComponent
        if name.hasSuffix(".asset") && parentName.contains("MobileAsset") && parentName.contains("Simulator") { return true }
        if name.hasSuffix(".simruntime") && path.contains("/CoreSimulator/") { return true }
        if parent.hasSuffix("/CoreSimulator/Volumes") { return true }
        return false
    }

    // MARK: From Info.plist

    /// "iOS", "watchOS", "tvOS" or "visionOS" from a platform string such as "com.apple.platform.iphonesimulator",
    /// "iOS" or a MobileAsset folder name such as "com_apple_MobileAsset_watchOSSimulatorRuntime".
    static func platform(_ text: String) -> String? {
        let lower = text.lowercased()
        if lower.contains("watch") { return "watchOS" }
        if lower.contains("appletv") || lower.contains("tvos") { return "tvOS" }
        if lower.contains("xr") || lower.contains("vision") { return "visionOS" }
        if lower.contains("iphone") || lower.contains("ios") { return "iOS" }
        return nil
    }

    fileprivate static let platformKeys = ["SimulatorPlatform", "Platform", "PlatformName", "PlatformIdentifier", "platformIdentifier",
                               "CFBundleName"]
    fileprivate static let versionKeys = ["SimulatorVersion", "OSVersion", "Version", "ProductVersion", "CFBundleShortVersionString"]

    /// The name from an Info.plist, looking at the top level and at MobileAssetProperties. The platform may also
    /// come from the folder's path (its MobileAsset parent, or a bundle named "iOS 17.0.simruntime").
    static func name(info: [String: Any], path: String) -> String? {
        var dictionaries = [info]
        if let properties = info["MobileAssetProperties"] as? [String: Any] { dictionaries.insert(properties, at: 0) }
        func first(_ keys: [String]) -> String? {
            for dictionary in dictionaries {
                for key in keys {
                    if let value = dictionary[key] as? String, !value.isEmpty { return value }
                }
            }
            return nil
        }
        guard let rawVersion = first(versionKeys), let version = Self.version(rawVersion) else { return nil }
        guard let platform = first(platformKeys).flatMap(Self.platform) ?? Self.platform(path) else { return nil }
        return "\(platform) \(version) simulator"
    }

    /// "27.2" from "27.2", "iOS 27.2" or "27.2.1 (24C100)": the leading dotted number.
    static func version(_ text: String) -> String? {
        let pattern = /([0-9]+(?:\.[0-9]+)+|[0-9]+)/
        return text.firstMatch(of: pattern).map { String($0.output.1) }
    }

    // MARK: From simctl

    /// `xcrun simctl runtime list -j`: an object of runtimes by identifier.
    static func parseSimctl(_ data: Data) -> [Runtime] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return object.keys.sorted().compactMap { key -> Runtime? in
            guard let entry = object[key] as? [String: Any] else { return nil }
            let platformText = (entry["platformIdentifier"] as? String) ?? (entry["runtimeIdentifier"] as? String) ?? ""
            guard let platform = Self.platform(platformText), let rawVersion = entry["version"] as? String,
                  let version = Self.version(rawVersion) else { return nil }
            let paths = ["path", "mountPath", "runtimeBundlePath", "imagePath"].compactMap { entry[$0] as? String }
            return Runtime(platform: platform, version: version, build: entry["build"] as? String, paths: paths)
        }
    }

    /// The runtime whose paths are this folder or lie in it (or contain it), else whose build appears in the
    /// folder's name ("iOS_21A328").
    static func match(_ path: String, in runtimes: [Runtime]) -> Runtime? {
        let folder = (path as NSString).lastPathComponent
        if let byPath = runtimes.first(where: { runtime in
            runtime.paths.contains { $0 == path || $0.hasPrefix(path + "/") || path.hasPrefix($0 + "/") }
        }) { return byPath }
        return runtimes.first { runtime in
            guard let build = runtime.build, !build.isEmpty else { return false }
            return folder.contains(build)
        }
    }

    /// Info.plist first, then simctl, then "Simulator runtime".
    static func resolve(_ path: String, info: [String: Any]?, runtimes: [Runtime]) -> String {
        if let info, let name = name(info: info, path: path) { return name }
        if let runtime = match(path, in: runtimes) { return runtime.name }
        return fallback
    }

    // MARK: I/O

    /// The folder's Info.plist, or its Contents/Info.plist for a bundle.
    static func readInfo(_ path: String) -> [String: Any]? {
        for candidate in [path + "/Info.plist", path + "/Contents/Info.plist"] {
            guard let data = FileManager.default.contents(atPath: candidate),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { continue }
            return plist
        }
        return nil
    }

    /// Runs `xcrun simctl runtime list -j` once, stopping it after `timeout`. Nil when it fails, times out, or Xcode
    /// is not there.
    static func runSimctl(timeout: TimeInterval = 5) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl", "runtime", "list", "-j"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: stop)
        // Reading to the end returns once it exits, or once it is stopped.
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return data
    }
}

/// Folder names that appear more than once at one map level get the owner in plain words: "(your user)" for paths in
/// the home folder, "(all users)" for /Library, otherwise the parent folder's name. Pure.
enum DuplicateNames {
    static func owner(_ path: String, home: String) -> String {
        if path == home || path.hasPrefix(home + "/") { return "your user" }
        if path.hasPrefix("/Library/") { return "all users" }
        return parentName(path)
    }

    fileprivate static func parentName(_ path: String) -> String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent == "/" ? "/" : (parent as NSString).lastPathComponent
    }

    /// Names for `items` (name and path), each unique where it can be. Names that appear once stay as they are.
    static func disambiguate(_ items: [(name: String, path: String?)], home: String) -> [String] {
        var counts: [String: Int] = [:]
        for item in items { counts[item.name, default: 0] += 1 }
        var result = items.map(\.name)
        for name in counts.keys where counts[name, default: 0] > 1 {
            let located = items.indices.compactMap { index in
                items[index].name == name ? items[index].path.map { (index: index, path: $0) } : nil
            }
            let indices = located.map(\.index)
            let owners = located.map { owner($0.path, home: home) }
            // Owners that do not tell them apart give way to the parent folder's name.
            let labels = Set(owners).count == owners.count ? owners : located.map { parentName($0.path) }
            for (index, label) in zip(indices, labels) { result[index] = "\(name) (\(label))" }
        }
        return result
    }
}
