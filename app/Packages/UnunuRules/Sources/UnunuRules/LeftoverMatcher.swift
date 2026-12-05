// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CoreServices
import Foundation
import UnunuScan

// Leftovers of uninstalled apps, docs/03 "Leftovers of uninstalled apps".
// Read-only: lists directories and reads installed apps' Info.plist files. Never reads a leftover's contents.

/// The apps installed in the context's application folders.
private struct AppInventory: Sendable {
    /// Lowercased.
    var bundleIds: Set<String> = []
    /// Lowercased CFBundleName, CFBundleDisplayName, CFBundleExecutable and the folder name without ".app".
    var names: Set<String> = []
    /// First two components of each bundle id, lowercased, such as "com.maxon".
    var vendorKeys: Set<String> = []

    fileprivate static let searchDepth = 3

    static func build(_ context: MatchContext) -> AppInventory {
        var inventory = AppInventory()
        for folder in context.applicationFolders {
            guard let root = LeftoverMatcher.resolve(folder, context: context) else { continue }
            inventory.collect(root, level: 1)
        }
        return inventory
    }

    private mutating func collect(_ directory: String, level: Int) {
        for name in Glob.list(directory).sorted() {
            let path = Glob.join(directory, name)
            guard Glob.fileType(path) == .directory else { continue }  // never follows symlinks
            if name.lowercased().hasSuffix(".app") {
                add(app: path, folderName: String(name.dropLast(4)))
            } else if level < Self.searchDepth {
                collect(path, level: level + 1)
            }
        }
    }

    private mutating func add(app path: String, folderName: String) {
        names.insert(folderName.lowercased())
        var infos: [[String: Any]] = []
        if let info = Bundle(url: URL(fileURLWithPath: path))?.infoDictionary { infos.append(info) }
        infos += Self.wrappedInfos(path)
        for info in infos { add(info: info) }
    }

    /// An iPhone or iPad app installed on a Mac is a wrapper: `<Name>.app/Wrapper/<Name>.app/Info.plist` holds its
    /// bundle id (`WrappedBundle` is a symlink to it, never followed here). Read-only.
    fileprivate static func wrappedInfos(_ path: String) -> [[String: Any]] {
        let wrapper = Glob.join(path, "Wrapper")
        guard Glob.fileType(wrapper) == .directory else { return [] }
        return Glob.list(wrapper).sorted().compactMap { name -> [String: Any]? in
            let inner = Glob.join(wrapper, name)
            guard name.lowercased().hasSuffix(".app"), Glob.fileType(inner) == .directory else { return nil }
            let plist = Glob.join(inner, "Info.plist")
            guard Glob.fileType(plist) == .regular, let data = FileManager.default.contents(atPath: plist) else { return nil }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        }
    }

    private mutating func add(info: [String: Any]) {
        for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] {
            if let value = info[key] as? String, !value.isEmpty { names.insert(value.lowercased()) }
        }
        if let id = info["CFBundleIdentifier"] as? String, !id.isEmpty {
            bundleIds.insert(id.lowercased())
            if let key = LeftoverMatcher.vendorKey(id) { vendorKeys.insert(key) }
        }
    }
}

/// One direct child of a searched location.
private struct LeftoverEntry: Sendable {
    let path: String
    /// The file or folder name as listed.
    let name: String
    /// The name with ".plist", ".savedState" or ".binarycookies" removed, and for Group Containers the team id
    /// and "group." prefix removed.
    let id: String
    let isDirectory: Bool
}

enum LeftoverMatcher {
    fileprivate static let homeLocations = [
        "~/Library/Application Support", "~/Library/Preferences", "~/Library/Caches", "~/Library/Containers",
        "~/Library/Group Containers", "~/Library/Saved Application State", "~/Library/Logs", "~/Library/HTTPStorages",
        "~/Library/WebKit",
    ]
    fileprivate static let systemLocations = ["/Library/Application Support", "/Library/Preferences", "/Library/Caches", "/Library/Logs"]
    fileprivate static let strippedSuffixes = [".plist", ".savedState", ".binarycookies"]

    // MARK: Matching

    /// Matches all `rules` (leftover rules) against one listing of the locations and one app inventory.
    static func match(_ rules: [Rule], neverLeftover: [String], context: MatchContext)
        async throws -> (results: [RuleMatchResult], errors: [RuleError]) {
        let leftovers: [(rule: Rule, match: LeftoverMatch)] = rules.compactMap { rule in
            if case .leftover(let match) = rule.match { (rule, match) } else { nil }
        }
        guard !leftovers.isEmpty else { return ([], []) }

        let inventory = AppInventory.build(context)
        let entries = listEntries(context).filter { !isNeverLeftover($0, neverLeftover) }
        let vendorRules = leftovers.filter { !$0.match.generic }
        let genericRules = leftovers.filter { $0.match.generic }

        // Per vendor rule: is any of its apps still installed?
        let vendorInstalled = vendorRules.map { entry in
            let prefixes = entry.match.bundleIdPrefixes.map { $0.lowercased() }
            return inventory.bundleIds.contains { id in prefixes.contains { hasComponentPrefix(id, $0) } }
                || entry.match.appNames.contains { inventory.names.contains($0.lowercased()) }
        }

        var found: [(rule: Rule, entry: LeftoverEntry, matchedName: String)] = []
        var vendorMatched = Set<String>()
        for item in entries {
            for (index, vendor) in vendorRules.enumerated() {
                guard let matchedName = vendorMatch(item, vendor.match) else { continue }
                vendorMatched.insert(item.path)
                if vendorInstalled[index] || context.isAppRegistered?(item.id) == true { continue }
                found.append((vendor.rule, item, matchedName))
            }
        }
        for item in entries where !vendorMatched.contains(item.path) && looksLikeBundleId(item.id)
            && !item.id.lowercased().hasPrefix("com.apple.") {
            guard let key = vendorKey(item.id), !inventory.vendorKeys.contains(key) else { continue }
            if genericRules.isEmpty || context.isAppRegistered?(item.id) == true { continue }
            for generic in genericRules { found.append((generic.rule, item, key)) }
        }

        let walker = DirectoryWalker(options: ScanOptions(retainDepth: 0, countExternalLinksAsShared: true))
        var results: [RuleMatchResult] = []
        var errors: [RuleError] = []
        for (rule, item, matchedName) in found {
            try Task.checkCancellation()
            var result: RuleMatchResult
            if item.isDirectory {
                do {
                    let root = try await walker.scan(URL(fileURLWithPath: item.path)).root
                    result = RuleMatchResult(
                        ruleId: rule.id, path: item.path, kind: .folder, allocatedSize: root.allocatedSize,
                        sharedElsewhereBytes: root.sharedElsewhereBytes, fileCount: root.fileCount,
                        newestModification: root.newestModification, fullyReadable: root.fullyReadable)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    errors.append(RuleError(ruleId: rule.id, message: "\(item.path): \(error)"))
                    continue
                }
            } else {
                let url = URL(fileURLWithPath: item.path)
                guard let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .contentModificationDateKey])
                else { continue }
                result = RuleMatchResult(
                    ruleId: rule.id, path: item.path, kind: .file, allocatedSize: Int64(values.totalFileAllocatedSize ?? 0),
                    fileCount: 1, newestModification: values.contentModificationDate, fullyReadable: true)
            }
            result.matchedName = matchedName
            if result.allocatedSize >= rule.minSize { results.append(result) }
        }
        return (results, errors)
    }

    /// The prefix or folder name of `match` that `entry` matches, as written in the rule.
    fileprivate static func vendorMatch(_ entry: LeftoverEntry, _ match: LeftoverMatch) -> String? {
        let id = entry.id.lowercased()
        if let prefix = match.bundleIdPrefixes.first(where: { hasComponentPrefix(id, $0.lowercased()) }) { return prefix }
        return match.folderNames.first { name in
            name.caseInsensitiveCompare(entry.name) == .orderedSame || name.caseInsensitiveCompare(entry.id) == .orderedSame
        }
    }

    fileprivate static func isNeverLeftover(_ entry: LeftoverEntry, _ neverLeftover: [String]) -> Bool {
        let id = entry.id.lowercased()
        return neverLeftover.contains { allowed in
            allowed.caseInsensitiveCompare(entry.name) == .orderedSame || hasComponentPrefix(id, allowed.lowercased())
        }
    }

    // MARK: Entries

    /// Direct children of every location that exists. Symlinks, special files and hidden names are skipped.
    fileprivate static func listEntries(_ context: MatchContext) -> [LeftoverEntry] {
        var entries: [LeftoverEntry] = []
        for location in homeLocations + systemLocations {
            guard let directory = resolve(location, context: context), Glob.fileType(directory) == .directory else { continue }
            let groupContainers = location.hasSuffix("/Group Containers")
            for name in Glob.list(directory).sorted() where !name.hasPrefix(".") {
                let path = Glob.join(directory, name)
                let type = Glob.fileType(path)
                guard type == .directory || type == .regular else { continue }
                entries.append(LeftoverEntry(path: path, name: name, id: normalize(name, groupContainer: groupContainers),
                                             isDirectory: type == .directory))
            }
        }
        return entries
    }

    static func normalize(_ name: String, groupContainer: Bool) -> String {
        var id = name
        for suffix in strippedSuffixes where id.hasSuffix(suffix) && id.count > suffix.count {
            id.removeLast(suffix.count)
            break
        }
        if groupContainer {
            let chars = Array(id)
            if chars.count > 11, chars[10] == ".",
               chars[0..<10].allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) {
                id = String(chars[11...])
            }
            if id.hasPrefix("group.") { id.removeFirst("group.".count) }
        }
        return id
    }

    // MARK: Helpers

    /// At least 3 dot-separated components of letters, digits, "-" or "_".
    fileprivate static func looksLikeBundleId(_ id: String) -> Bool {
        let components = id.split(separator: ".", omittingEmptySubsequences: false)
        return components.count >= 3 && components.allSatisfy { component in
            !component.isEmpty && component.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }

    /// First two components, lowercased.
    fileprivate static func vendorKey(_ id: String) -> String? {
        let components = id.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard components.count >= 2, !components[0].isEmpty, !components[1].isEmpty else { return nil }
        return components[0] + "." + components[1]
    }

    /// "com.maxon" is a prefix of "com.maxon" and "com.maxon.cinema4d", not of "com.maxonite". Both lowercased.
    static func hasComponentPrefix(_ id: String, _ prefix: String) -> Bool {
        !prefix.isEmpty && (id == prefix || id.hasPrefix(prefix + "."))
    }

    /// "~/" against the home (symlinks in the home path resolved once), absolute paths under `systemRoot`.
    static func resolve(_ location: String, context: MatchContext) -> String? {
        if location.hasPrefix("~/") {
            return Glob.realPath(context.home.standardizedFileURL.path) + "/" + location.dropFirst(2)
        }
        guard location.hasPrefix("/") else { return nil }
        var root = context.systemRoot
        while root.count > 1 && root.hasSuffix("/") { root.removeLast() }
        return root == "/" ? location : Glob.realPath(root) + location
    }

    /// Launch Services: is any app with exactly this bundle id known anywhere on the Mac?
    @Sendable static func launchServicesKnows(_ bundleId: String) -> Bool {
        guard let urls = LSCopyApplicationURLsForBundleIdentifier(bundleId as CFString, nil)?.takeRetainedValue() else {
            return false
        }
        return CFArrayGetCount(urls) > 0
    }
}
