// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

// Rule library updates: docs/03-rule-library.md "Where rules live", docs/06-tech-architecture.md "Network".
//
// Only two URLs are ever requested, baseURL + "rules.json" and baseURL + "rules.json.sig". Nothing about the user or
// the Mac is sent: no query, no cookies, no identifiers, only the User-Agent "Ununu/<app version>".

public protocol RulesFetching: Sendable {
    func fetch(_ url: URL) async throws -> (data: Data, statusCode: Int)
}

public enum RulesFetchError: Error, Equatable, CustomStringConvertible {
    case notHTTPS(String)
    case tooLarge(maxBytes: Int)
    case notHTTP

    public var description: String {
        switch self {
        case .notHTTPS(let url): "Only HTTPS is allowed: \(url)"
        case .tooLarge(let maxBytes): "The response is larger than \(maxBytes) bytes"
        case .notHTTP: "The response is not an HTTP response"
        }
    }
}

/// Fetches with an ephemeral session: no cookies, no cache, no credential storage, 15 second timeout, HTTPS only
/// (redirects included), at most 2,000,000 bytes.
public struct URLSessionRulesFetcher: RulesFetching {
    public static let maxBytes = 2_000_000
    public static let timeout: TimeInterval = 15

    public let userAgent: String
    private let session: URLSession

    public init(appVersion: String) {
        userAgent = "Ununu/\(appVersion)"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.timeout
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        session = URLSession(configuration: configuration)
    }

    public func fetch(_ url: URL) async throws -> (data: Data, statusCode: Int) {
        try Self.requireHTTPS(url)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: Self.timeout)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request, delegate: HTTPSOnlyRedirects())
        guard let http = response as? HTTPURLResponse else { throw RulesFetchError.notHTTP }
        if http.expectedContentLength > Int64(Self.maxBytes) { throw RulesFetchError.tooLarge(maxBytes: Self.maxBytes) }
        var data = Data()
        data.reserveCapacity(min(Self.maxBytes, max(0, Int(http.expectedContentLength))))
        for try await byte in bytes {
            data.append(byte)
            if data.count > Self.maxBytes { throw RulesFetchError.tooLarge(maxBytes: Self.maxBytes) }
        }
        return (try Self.limited(data), http.statusCode)
    }

    /// The size check: more than `maxBytes` throws.
    public static func limited(_ data: Data) throws -> Data {
        guard data.count <= maxBytes else { throw RulesFetchError.tooLarge(maxBytes: maxBytes) }
        return data
    }

    public static func requireHTTPS(_ url: URL) throws {
        guard url.scheme?.lowercased() == "https" else { throw RulesFetchError.notHTTPS(url.absoluteString) }
    }
}

/// Refuses a redirect to anything but HTTPS.
private final class HTTPSOnlyRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    fileprivate func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request.url?.scheme?.lowercased() == "https" ? request : nil
    }
}

public enum RuleSource: String, Codable, Sendable {
    case bundled, cached
}

public enum UpdateOutcome: Sendable, Equatable {
    case updated(version: String)
    case upToDate(version: String)
    case skippedRecentlyChecked
    case disabledNoTrustedKey
    case rejected(String)
    case failed(String)
}

/// Fetches, checks and caches signed rule library updates, and picks the library the app uses.
///
/// Files in the cache directory (mode 0600, folder 0700, written atomically):
/// - `rules-cache.json` and `rules-cache.json.sig`: the last update that passed every check.
/// - `rules-update-state.json`: when the last check ran and whether it succeeded.
/// - `rules-cache.rejected-<date>.json` (and `.json.sig`): a cached file that failed a check at launch, set aside,
///   never deleted.
public struct RulesUpdater: Sendable {
    public static let cacheFileName = "rules-cache.json"
    public static let cacheSignatureFileName = "rules-cache.json.sig"
    public static let stateFileName = "rules-update-state.json"
    public static let successInterval: TimeInterval = 24 * 3600
    public static let failureInterval: TimeInterval = 3600

    public let cacheDirectory: URL
    public let trustedKeys: [String]
    public let bundledData: Data
    public let appVersion: String
    public let fetcher: any RulesFetching
    public let baseURL: URL
    public let now: @Sendable () -> Date

    /// Where rule updates live. A fixed, valid address, so it always parses.
    public static let defaultBaseURL: URL = {
        guard let url = URL(string: "https://ununu.app/rules/v1/") else { preconditionFailure("invalid rules URL") }
        return url
    }()

    /// `fetcher` nil means a `URLSessionRulesFetcher` for `appVersion`.
    public init(cacheDirectory: URL, trustedKeys: [String] = TrustedKeys.rules, bundledData: Data, appVersion: String,
                fetcher: (any RulesFetching)? = nil, baseURL: URL = RulesUpdater.defaultBaseURL,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.cacheDirectory = cacheDirectory
        self.trustedKeys = trustedKeys
        self.bundledData = bundledData
        self.appVersion = appVersion
        self.fetcher = fetcher ?? URLSessionRulesFetcher(appVersion: appVersion)
        self.baseURL = baseURL
        self.now = now
    }

    /// ~/Library/Application Support/Ununu.
    public static var standardCacheDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Ununu", isDirectory: true)
    }

    var cacheURL: URL { cacheDirectory.appendingPathComponent(Self.cacheFileName) }
    var cacheSignatureURL: URL { cacheDirectory.appendingPathComponent(Self.cacheSignatureFileName) }
    var stateURL: URL { cacheDirectory.appendingPathComponent(Self.stateFileName) }

    // MARK: The library in use

    /// The bundled library, or the cached update when it passes every check again (signature against the trusted
    /// keys, RuleLoader) and its version is higher. A cached file that fails a check is set aside as
    /// `rules-cache.rejected-<date>.json` and the bundled file is used. With no trusted key the cache is ignored and
    /// left alone. Throws only when the bundled file itself does not load.
    public func effectiveLibrary() throws -> (result: LoadResult, source: RuleSource, version: String) {
        let bundled = try RuleLoader.load(data: bundledData, appVersion: appVersion)
        let bundledResult = (result: bundled, source: RuleSource.bundled, version: bundled.library.version)
        guard !trustedKeys.isEmpty,
              let data = try? Data(contentsOf: cacheURL),
              let signature = try? String(contentsOf: cacheSignatureURL, encoding: .utf8) else { return bundledResult }

        guard RulesSigning.verify(data, signatureText: signature, publicKeys: trustedKeys),
              let cached = try? RuleLoader.load(data: data, appVersion: appVersion),
              let cachedVersion = SemanticVersion(cached.library.version) else {
            setAsideCache()
            return bundledResult
        }
        guard let bundledVersion = SemanticVersion(bundled.library.version), cachedVersion > bundledVersion else {
            return bundledResult  // An older cache after an app update: valid, just not newer. Left in place.
        }
        return (cached, .cached, cached.library.version)
    }

    /// Renames the cache and its signature to rules-cache.rejected-<date>.json(.sig), never over an existing file.
    private func setAsideCache() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withTimeZone]  // no colons
        let stamp = formatter.string(from: now())
        for attempt in 0..<100 {
            let base = "rules-cache.rejected-\(stamp)\(attempt == 0 ? "" : "-\(attempt)").json"
            let target = cacheDirectory.appendingPathComponent(base).path
            if renamex_np(cacheURL.path, target, UInt32(RENAME_EXCL)) == 0 {
                _ = renamex_np(cacheSignatureURL.path, target + ".sig", UInt32(RENAME_EXCL))
                return
            }
            if errno != EEXIST { return }
        }
    }

    // MARK: Checking for an update

    struct UpdateState: Codable, Equatable {
        var lastAttemptAt: Date
        var lastSucceeded: Bool
    }

    /// When the last update check ran, from `rules-update-state.json`; nil when it never ran.
    public var lastCheckedAt: Date? { loadState()?.lastAttemptAt }

    func loadState() -> UpdateState? {
        guard let data = try? Data(contentsOf: stateURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(UpdateState.self, from: data)
    }

    /// See docs/03 "Where rules live". Updated and up to date count as a successful check; rejected and failed as a
    /// failed one.
    public func checkForUpdate(force: Bool = false) async -> UpdateOutcome {
        if trustedKeys.isEmpty { return .disabledNoTrustedKey }
        let started = now()
        if !force, let state = loadState() {
            let since = started.timeIntervalSince(state.lastAttemptAt)
            if since >= 0 && since < (state.lastSucceeded ? Self.successInterval : Self.failureInterval) {
                return .skippedRecentlyChecked
            }
        }
        let outcome = await check()
        let succeeded: Bool
        switch outcome {
        case .updated, .upToDate: succeeded = true
        default: succeeded = false
        }
        recordState(UpdateState(lastAttemptAt: started, lastSucceeded: succeeded))
        return outcome
    }

    private func check() async -> UpdateOutcome {
        let rulesURL = baseURL.appendingPathComponent("rules.json")
        let signatureURL = baseURL.appendingPathComponent("rules.json.sig")
        let data: Data, signatureData: Data
        do {
            try URLSessionRulesFetcher.requireHTTPS(rulesURL)
            let rules = try await fetcher.fetch(rulesURL)
            guard rules.statusCode == 200 else { return .failed("rules.json: HTTP \(rules.statusCode)") }
            let signature = try await fetcher.fetch(signatureURL)
            guard signature.statusCode == 200 else { return .failed("rules.json.sig: HTTP \(signature.statusCode)") }
            data = try URLSessionRulesFetcher.limited(rules.data)
            signatureData = try URLSessionRulesFetcher.limited(signature.data)
        } catch {
            return .failed(String(describing: error))
        }

        guard RulesSigning.verify(data, signatureText: String(decoding: signatureData, as: UTF8.self), publicKeys: trustedKeys) else {
            return .rejected("Signature did not match")
        }

        let loaded: LoadResult
        do {
            loaded = try RuleLoader.load(data: data, appVersion: appVersion)
        } catch RuleLibraryError.requiresNewerApp {
            return .rejected("Needs a newer Ununu")
        } catch RuleLibraryError.invalid(let problems) {
            return .rejected(problems.first ?? "The rule library is invalid")
        } catch {
            return .rejected(String(describing: error))
        }

        let current: String
        do {
            current = try effectiveLibrary().version
        } catch {
            return .failed("The bundled rules could not be loaded: \(error)")
        }
        guard let fetched = SemanticVersion(loaded.library.version), let inUse = SemanticVersion(current) else {
            return .rejected("The version is not MAJOR.MINOR.PATCH")
        }
        if fetched == inUse { return .upToDate(version: current) }
        if fetched < inUse { return .rejected("Older than the rules already in use") }

        do {
            try prepareDirectory()
            try RulesSigning.writeAtomically(data, to: cacheURL.path, mode: 0o600)
            try RulesSigning.writeAtomically(signatureData, to: cacheSignatureURL.path, mode: 0o600)
        } catch {
            return .failed(String(describing: error))
        }
        return .updated(version: loaded.library.version)
    }

    private func prepareDirectory() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: cacheDirectory.path) {
            try fm.createDirectory(at: cacheDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    private func recordState(_ state: UpdateState) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        try? prepareDirectory()
        try? RulesSigning.writeAtomically(data, to: stateURL.path, mode: 0o600)
    }
}
