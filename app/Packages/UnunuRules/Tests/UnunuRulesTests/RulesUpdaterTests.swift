// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
@testable import UnunuRules

// Rule updates and signing. Temp folders, generated keys and an injected fetcher only: no network, no Keychain.

private func library(_ version: String, minAppVersion: String? = nil, duplicateId: Bool = false) -> Data {
    let rule = """
        {"id":"npm-cache","name":"npm cache","category":"developer","explain":"e","after":"a","safety":"safe","stage":2,
         "source":"s","match":{"type":"path","paths":["~/.npm/_cacache"]},"action":{"preferred":{"type":"trash"}}}
        """
    let minimum = minAppVersion.map { "\"minAppVersion\":\"\($0)\"," } ?? ""
    return Data("{\"version\":\"\(version)\",\(minimum)\"rules\":[\(rule)\(duplicateId ? "," + rule : "")]}".utf8)
}

private func tempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-updater-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func withTemp<T>(_ body: (URL) async throws -> T) async throws -> T {
    let folder = try tempFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    return try await body(folder)
}

/// Serves rules.json and rules.json.sig from memory and counts calls.
private final class MockFetcher: RulesFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: (Data, Int)] = [:]
    private var error: Error?
    private(set) var calls: [URL] = []

    func serve(_ data: Data, signature: String, status: Int = 200) {
        lock.withLock {
            responses["rules.json"] = (data, status)
            responses["rules.json.sig"] = (Data(signature.utf8), status)
            error = nil
        }
    }

    func fail(with error: Error) { lock.withLock { self.error = error } }

    var callCount: Int { lock.withLock { calls.count } }

    func fetch(_ url: URL) async throws -> (data: Data, statusCode: Int) {
        try lock.withLock {
            calls.append(url)
            if let error { throw error }
            let response = responses[url.lastPathComponent] ?? (Data(), 404)
            return (response.0, response.1)
        }
    }
}

/// Mutable clock for rate limit tests.
private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current += seconds } }
}

private struct Keys {
    let privateKey: String
    let publicKey: String
    init() { (privateKey, publicKey) = RulesSigning.generateKeyPair() }
    func sign(_ data: Data) throws -> String { try RulesSigning.signature(for: data, privateKey: privateKey) }
}

private func updater(_ cache: URL, keys: [String], bundled: String = "0.2.0", fetcher: MockFetcher,
                     baseURL: String = "https://ununu.app/rules/v1/", clock: Clock = Clock()) -> RulesUpdater {
    RulesUpdater(cacheDirectory: cache, trustedKeys: keys, bundledData: library(bundled), appVersion: "1.0.0",
                 fetcher: fetcher, baseURL: URL(string: baseURL)!, now: { clock.now })
}

private func mode(_ path: String) throws -> Int {
    (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

private func names(_ folder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
}

@Test func keygenSignVerify() async throws {
    try await withTemp { folder in
        let keyFile = folder.appendingPathComponent("signing.key")
        let publicKey = try RulesSigning.keygen(keyFile: keyFile)
        #expect(try mode(keyFile.path) == 0o600)
        #expect(throws: RulesSigning.SigningError.keyFileExists(keyFile.path)) { try RulesSigning.keygen(keyFile: keyFile) }

        let rules = folder.appendingPathComponent("rules.json")
        try library("0.3.0").write(to: rules)
        let signedBy = try RulesSigning.sign(rulesFile: rules, privateKey: try String(contentsOf: keyFile, encoding: .utf8))
        #expect(signedBy == publicKey)
        let sigText = try String(contentsOfFile: rules.path + ".sig", encoding: .utf8)
        #expect(sigText.hasSuffix("\n") && sigText.split(separator: "\n").count == 1)
        #expect(RulesSigning.verify(rulesFile: rules, signatureFile: URL(fileURLWithPath: rules.path + ".sig"), publicKey: publicKey))
    }
}

@Test func changedByteIsRejected() async throws {
    try await withTemp { folder in
        let keys = Keys()
        let data = library("0.3.0")
        let signature = try keys.sign(data)
        var changed = data
        changed[changed.count / 2] ^= 0x01
        #expect(!RulesSigning.verify(changed, signatureText: signature, publicKeys: [keys.publicKey]))

        let cache = folder.appendingPathComponent("cache")
        let fetcher = MockFetcher()
        fetcher.serve(changed, signature: signature)
        #expect(await updater(cache, keys: [keys.publicKey], fetcher: fetcher).checkForUpdate() == .rejected("Signature did not match"))
        #expect(!FileManager.default.fileExists(atPath: cache.appendingPathComponent("rules-cache.json").path))
        #expect(!FileManager.default.fileExists(atPath: cache.appendingPathComponent("rules-cache.json.sig").path))
    }
}

@Test func wrongKeyRejectedAndRotationWorks() async throws {
    try await withTemp { folder in
        let old = Keys(), new = Keys(), stranger = Keys()
        let data = library("0.3.0")
        let fetcher = MockFetcher()
        fetcher.serve(data, signature: try stranger.sign(data))
        #expect(await updater(folder, keys: [old.publicKey], fetcher: fetcher).checkForUpdate(force: true)
            == .rejected("Signature did not match"))

        fetcher.serve(data, signature: try new.sign(data))
        #expect(await updater(folder, keys: [old.publicKey, new.publicKey], fetcher: fetcher).checkForUpdate(force: true)
            == .updated(version: "0.3.0"))
    }
}

@Test func noTrustedKeyNeverFetches() async throws {
    try await withTemp { folder in
        let fetcher = MockFetcher()
        let sut = updater(folder, keys: [], fetcher: fetcher)
        #expect(await sut.checkForUpdate() == .disabledNoTrustedKey)
        #expect(await sut.checkForUpdate(force: true) == .disabledNoTrustedKey)
        #expect(fetcher.callCount == 0)
        #expect(names(folder).isEmpty)  // no state written either
        #expect(RulesUpdater(cacheDirectory: folder, bundledData: library("0.2.0"), appVersion: "1.0.0").trustedKeys.isEmpty)
    }
}

@Test func rollbackIsBlocked() async throws {
    try await withTemp { folder in
        let keys = Keys()
        let fetcher = MockFetcher()
        let sut = updater(folder, keys: [keys.publicKey], bundled: "0.2.0", fetcher: fetcher)
        for (version, outcome) in [("0.1.0", UpdateOutcome.rejected("Older than the rules already in use")),
                                   ("0.2.0", .upToDate(version: "0.2.0")), ("0.3.0", .updated(version: "0.3.0"))] {
            let data = library(version)
            fetcher.serve(data, signature: try keys.sign(data))
            #expect(await sut.checkForUpdate(force: true) == outcome, "\(version)")
        }
        #expect(try Data(contentsOf: folder.appendingPathComponent("rules-cache.json")) == library("0.3.0"))
        #expect(try sut.effectiveLibrary().source == .cached)

        // The signed 0.2.0 is now older than the cached 0.3.0.
        let older = library("0.2.0")
        fetcher.serve(older, signature: try keys.sign(older))
        #expect(await sut.checkForUpdate(force: true) == .rejected("Older than the rules already in use"))
    }
}

@Test func signedButInvalidIsRejected() async throws {
    try await withTemp { folder in
        let keys = Keys()
        let fetcher = MockFetcher()
        let sut = updater(folder, keys: [keys.publicKey], fetcher: fetcher)
        let duplicate = library("0.3.0", duplicateId: true)
        fetcher.serve(duplicate, signature: try keys.sign(duplicate))
        #expect(await sut.checkForUpdate(force: true) == .rejected("rule 'npm-cache': duplicate id"))

        let newer = library("0.3.0", minAppVersion: "2.0.0")
        fetcher.serve(newer, signature: try keys.sign(newer))
        #expect(await sut.checkForUpdate(force: true) == .rejected("Needs a newer Ununu"))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("rules-cache.json").path))
    }
}

/// A fetcher whose responses go through URLSessionRulesFetcher's size check.
private struct OversizeFetcher: RulesFetching {
    func fetch(_ url: URL) async throws -> (data: Data, statusCode: Int) {
        (try URLSessionRulesFetcher.limited(Data(count: 2_000_001)), 200)
    }
}

@Test func sizeLimitAndHTTPS() async throws {
    try await withTemp { folder in
        let keys = Keys()
        #expect(throws: RulesFetchError.tooLarge(maxBytes: 2_000_000)) { try URLSessionRulesFetcher.limited(Data(count: 2_000_001)) }
        #expect(try URLSessionRulesFetcher.limited(Data(count: 2_000_000)).count == 2_000_000)
        let big = RulesUpdater(cacheDirectory: folder, trustedKeys: [keys.publicKey], bundledData: library("0.2.0"),
                               appVersion: "1.0.0", fetcher: OversizeFetcher())
        guard case .failed = await big.checkForUpdate(force: true) else { Issue.record("expected failed"); return }

        let fetcher = MockFetcher()
        let data = library("0.3.0")
        fetcher.serve(data, signature: try keys.sign(data))
        let http = updater(folder, keys: [keys.publicKey], fetcher: fetcher, baseURL: "http://ununu.app/rules/v1/")
        guard case .failed = await http.checkForUpdate(force: true) else { Issue.record("expected failed"); return }
        #expect(fetcher.callCount == 0)

        // The real fetcher refuses http before any request.
        await #expect(throws: RulesFetchError.notHTTPS("http://ununu.app/rules/v1/rules.json")) {
            try await URLSessionRulesFetcher(appVersion: "1.0.0").fetch(URL(string: "http://ununu.app/rules/v1/rules.json")!)
        }
    }
}

@Test func rateLimits() async throws {
    try await withTemp { folder in
        let keys = Keys(), clock = Clock(), fetcher = MockFetcher()
        let sut = updater(folder, keys: [keys.publicKey], fetcher: fetcher, clock: clock)
        let data = library("0.3.0")
        fetcher.serve(data, signature: try keys.sign(data))
        #expect(await sut.checkForUpdate() == .updated(version: "0.3.0"))
        clock.advance(23 * 3600)
        #expect(await sut.checkForUpdate() == .skippedRecentlyChecked)
        #expect(await sut.checkForUpdate(force: true) == .upToDate(version: "0.3.0"))
        clock.advance(24 * 3600 + 1)
        #expect(await sut.checkForUpdate() == .upToDate(version: "0.3.0"))

        fetcher.fail(with: URLError(.notConnectedToInternet))
        clock.advance(24 * 3600 + 1)
        guard case .failed = await sut.checkForUpdate() else { Issue.record("expected failed"); return }
        let calls = fetcher.callCount
        clock.advance(59 * 60)
        #expect(await sut.checkForUpdate() == .skippedRecentlyChecked)
        #expect(fetcher.callCount == calls)
        clock.advance(60 + 1)
        guard case .failed = await sut.checkForUpdate() else { Issue.record("expected a new check"); return }
        #expect(fetcher.callCount > calls)
    }
}

@Test func effectiveLibraryPicksAndRechecks() async throws {
    try await withTemp { folder in
        let keys = Keys()
        let fetcher = MockFetcher()
        let data = library("0.3.0")
        fetcher.serve(data, signature: try keys.sign(data))
        let sut = updater(folder, keys: [keys.publicKey], bundled: "0.2.0", fetcher: fetcher)
        #expect(try sut.effectiveLibrary().source == .bundled)
        #expect(await sut.checkForUpdate() == .updated(version: "0.3.0"))
        let cached = try sut.effectiveLibrary()
        #expect(cached.source == .cached && cached.version == "0.3.0")

        // Edited on disk after caching: set aside with its signature, bundled used.
        let cacheFile = folder.appendingPathComponent("rules-cache.json")
        try library("0.9.0").write(to: cacheFile)
        let fallback = try sut.effectiveLibrary()
        #expect(fallback.source == .bundled && fallback.version == "0.2.0")
        let listed = names(folder)
        #expect(!listed.contains("rules-cache.json") && !listed.contains("rules-cache.json.sig"))
        #expect(listed.contains { $0.hasPrefix("rules-cache.rejected-") && $0.hasSuffix(".json") })
        #expect(listed.contains { $0.hasPrefix("rules-cache.rejected-") && $0.hasSuffix(".json.sig") })

        // A cached 0.1.0 after an app update that bundles 0.2.0: bundled, cache left in place.
        let old = library("0.1.0")
        try old.write(to: cacheFile)
        try keys.sign(old).write(toFile: cacheFile.path + ".sig", atomically: true, encoding: .utf8)
        #expect(try sut.effectiveLibrary().source == .bundled)
        #expect(FileManager.default.fileExists(atPath: cacheFile.path))
    }
}

@Test func non200AndErrorsFailAndRecordTheAttempt() async throws {
    try await withTemp { folder in
        let keys = Keys(), clock = Clock(), fetcher = MockFetcher()
        let sut = updater(folder, keys: [keys.publicKey], fetcher: fetcher, clock: clock)
        let data = library("0.3.0")
        fetcher.serve(data, signature: try keys.sign(data), status: 503)
        #expect(await sut.checkForUpdate() == .failed("rules.json: HTTP 503"))
        #expect(sut.loadState() == RulesUpdater.UpdateState(lastAttemptAt: clock.now, lastSucceeded: false))

        clock.advance(2 * 3600)
        fetcher.fail(with: URLError(.timedOut))
        guard case .failed = await sut.checkForUpdate() else { Issue.record("expected failed"); return }
        #expect(sut.loadState() == RulesUpdater.UpdateState(lastAttemptAt: clock.now, lastSucceeded: false))
    }
}

@Test func cacheFilesArePrivate() async throws {
    try await withTemp { folder in
        let keys = Keys(), fetcher = MockFetcher()
        let cache = folder.appendingPathComponent("Ununu")
        let data = library("0.3.0")
        fetcher.serve(data, signature: try keys.sign(data))
        #expect(await updater(cache, keys: [keys.publicKey], fetcher: fetcher).checkForUpdate() == .updated(version: "0.3.0"))
        #expect(try mode(cache.path) == 0o700)
        #expect(names(cache) == ["rules-cache.json", "rules-cache.json.sig", "rules-update-state.json"])
        for name in names(cache) { #expect(try mode(cache.appendingPathComponent(name).path) == 0o600, "\(name)") }
    }
}

@Test func signRefusesAnInvalidFile() async throws {
    try await withTemp { folder in
        let keys = Keys()
        let rules = folder.appendingPathComponent("rules.json")
        try library("0.3.0", duplicateId: true).write(to: rules)
        #expect(throws: RulesSigning.SigningError.self) { try RulesSigning.sign(rulesFile: rules, privateKey: keys.privateKey) }
        #expect(!FileManager.default.fileExists(atPath: rules.path + ".sig"))

        // A valid file that needs a newer app is still signed.
        try library("0.3.0", minAppVersion: "9.0.0").write(to: rules)
        #expect(try RulesSigning.sign(rulesFile: rules, privateKey: keys.privateKey) == keys.publicKey)
    }
}

@Test func lastCheckedAtFollowsTheLastAttempt() async throws {
    try await withTemp { folder in
        let keys = Keys(), clock = Clock(), fetcher = MockFetcher()
        let sut = updater(folder, keys: [keys.publicKey], fetcher: fetcher, clock: clock)
        #expect(sut.lastCheckedAt == nil)
        let data = library("0.3.0")
        fetcher.serve(data, signature: try keys.sign(data))
        #expect(await sut.checkForUpdate() == .updated(version: "0.3.0"))
        #expect(sut.lastCheckedAt == clock.now)

        // A failed attempt counts too; a skipped one does not.
        clock.advance(25 * 3600)
        fetcher.fail(with: URLError(.notConnectedToInternet))
        guard case .failed = await sut.checkForUpdate() else { Issue.record("expected failed"); return }
        let failedAt = clock.now
        #expect(sut.lastCheckedAt == failedAt)
        clock.advance(60)
        #expect(await sut.checkForUpdate() == .skippedRecentlyChecked)
        #expect(sut.lastCheckedAt == failedAt)
    }
}

@Test func defaultBaseURLIsUsedForBothFiles() async throws {
    #expect(RulesUpdater.defaultBaseURL.scheme == "https")
    #expect(RulesUpdater.defaultBaseURL.absoluteString.hasSuffix("/"))
    try await withTemp { folder in
        let keys = Keys(), fetcher = MockFetcher()
        let data = library("0.3.0")
        fetcher.serve(data, signature: try keys.sign(data))
        let sut = RulesUpdater(cacheDirectory: folder, trustedKeys: [keys.publicKey], bundledData: library("0.2.0"),
                               appVersion: "1.0.0", fetcher: fetcher)
        #expect(sut.baseURL == RulesUpdater.defaultBaseURL)
        #expect(await sut.checkForUpdate() == .updated(version: "0.3.0"))
        #expect(Set(fetcher.calls.map(\.absoluteString)) == [RulesUpdater.defaultBaseURL.absoluteString + "rules.json",
                                                              RulesUpdater.defaultBaseURL.absoluteString + "rules.json.sig"])
    }
}
