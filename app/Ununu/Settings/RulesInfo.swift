// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Observation
import UnunuRules

/// The Rules tab: the library in use and the signed update check (RulesUpdater, unchanged).
@MainActor
@Observable
final class RulesInfo {
    private(set) var version = ""
    private(set) var ruleCount = 0
    private(set) var lastChecked: Date?
    private(set) var checking = false
    /// The last Check now's result, in plain words.
    private(set) var resultText: String?
    /// "Using the built-in rules" after an update failed to load or verify and the bundled rules took over.
    private(set) var fallbackNote: String?

    /// After an update was installed: AppModel marks the scan results stale.
    @ObservationIgnored var onUpdated: (() -> Void)?
    @ObservationIgnored private let makeUpdater: @Sendable () -> RulesUpdater?
    @ObservationIgnored private let check: @Sendable (RulesUpdater?) async -> UpdateOutcome

    /// `check` runs the update check; tests replace it to report an outcome without the network.
    init(makeUpdater: @escaping @Sendable () -> RulesUpdater? = RulesInfo.standardUpdater,
         check: @escaping @Sendable (RulesUpdater?) async -> UpdateOutcome = RulesInfo.forcedCheck) {
        self.makeUpdater = makeUpdater
        self.check = check
    }

    /// The existing signed update check, forced (Check now ignores the once-a-day limit).
    fileprivate nonisolated static func forcedCheck(_ updater: RulesUpdater?) async -> UpdateOutcome {
        guard let updater else { return .failed("rules.json is missing from the app bundle") }
        return await updater.checkForUpdate(force: true)
    }

    /// The bundled rules.json with the standard cache, as the scan uses it.
    fileprivate nonisolated static func standardUpdater() -> RulesUpdater? {
        guard let url = Bundle.main.url(forResource: "rules", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        return RulesUpdater(cacheDirectory: RulesUpdater.standardCacheDirectory, bundledData: data, appVersion: appVersion,
                            baseURL: Links.rulesBase)
    }

    func refresh() async {
        let make = makeUpdater
        let read = await Task.detached(priority: .userInitiated) { () -> (String, Int, Date?, String?)? in
            guard let updater = make(), let library = try? updater.effectiveLibrary() else { return nil }
            let note = EdgeStates.rulesNote(usingBuiltIn: library.source == .bundled,
                                            updateSetAside: Self.hasSetAsideUpdate(in: updater.cacheDirectory))
            return (library.version, library.result.library.rules.count, updater.lastCheckedAt, note)
        }.value
        guard let read else { return }
        (version, ruleCount, lastChecked, fallbackNote) = read
    }

    /// A cached update that failed a check is kept as rules-cache.rejected-<date>.json in the cache folder.
    nonisolated static func hasSetAsideUpdate(in directory: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.contains { $0.hasPrefix("rules-cache.rejected-") && $0.hasSuffix(".json") }
    }

    fileprivate enum LoadError: Error, CustomStringConvertible {
        case missingFromBundle

        var description: String { "rules.json is missing from the app bundle" }
    }

    /// The rules the scan uses: a valid cached update, else the bundled rules (an invalid update is set aside
    /// silently), else an error, which Overview and Cleanable show as "Rules could not load".
    nonisolated static func loadLibrary(bundledData: Data?, cacheDirectory: URL, appVersion: String,
                                        trustedKeys: [String] = TrustedKeys.rules) throws -> RuleLibrary {
        guard let bundledData else { throw LoadError.missingFromBundle }
        let updater = RulesUpdater(cacheDirectory: cacheDirectory, trustedKeys: trustedKeys, bundledData: bundledData,
                                   appVersion: appVersion)
        return try updater.effectiveLibrary().result.library
    }

    /// Check now: the existing signed update check, forced.
    func checkNow() async {
        guard !checking else { return }
        checking = true
        resultText = nil
        let make = makeUpdater, check = self.check
        let outcome = await Task.detached(priority: .userInitiated) { await check(make()) }.value
        await refresh()
        checking = false
        resultText = Self.text(for: outcome, ruleCount: ruleCount)
        if case .updated = outcome { onUpdated?() }
    }

    /// The result line.
    nonisolated static func text(for outcome: UpdateOutcome, ruleCount: Int) -> String {
        switch outcome {
        case .upToDate, .skippedRecentlyChecked:
            return "Up to date"
        case .updated(let version):
            return "Updated to \(version), \(ruleCount) \(ruleCount == 1 ? "rule" : "rules")"
        case .disabledNoTrustedKey:
            return "Rule updates are not turned on in this version of Ununu"
        case .rejected(let reason):
            if reason == "Signature did not match" { return "The update was not signed correctly, so it was ignored" }
            if reason == "Needs a newer Ununu" { return "The update needs a newer version of Ununu, so it was ignored" }
            if reason == "Older than the rules already in use" { return "Up to date" }
            return "The update could not be read, so it was ignored"
        case .failed(let reason):
            if reason.hasPrefix("The bundled rules") || reason.hasPrefix("rules.json is missing") {
                return "The rules inside Ununu could not be read"
            }
            if reason.hasPrefix("rules.json: HTTP") || reason.hasPrefix("rules.json.sig: HTTP") {
                return "Could not reach ununu.app"
            }
            if reason.contains("NSCocoaErrorDomain") || reason.contains("writeFailed") {
                return "The update could not be saved on this Mac"
            }
            return "Could not reach ununu.app"
        }
    }
}
