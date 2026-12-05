// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuRules

// Rule library tools.
//
//   swift run ununu-rules validate <file> [--app-version X.Y.Z]
//       Checks a rule library file and prints what it contains.
//   swift run ununu-rules match <file> [--home <path>] [--app-version X.Y.Z]
//       Runs the path and filetype rules of a library against this Mac and prints what they find. Read-only.
//   swift run ununu-rules keygen (--key-file <path> | --keychain)
//       Creates an Ed25519 signing key, stores the private key (never over an existing one), prints the public key.
//   swift run ununu-rules sign <rules.json> (--key-file <path> | --keychain)
//       Validates the file, writes <rules.json>.sig next to it, prints the public key that signed it.
//   swift run ununu-rules verify <rules.json> <rules.json.sig> --public-key <base64>
//       Prints Valid (exit 0) or Invalid (exit 1).
//   swift run ununu-rules check-update --cache-dir <path> [--force] [--base-url <https url>] [--app-version X.Y.Z]
//       Runs one update check with the bundled-in-repo rules/rules.json as the bundled file. Uses the network.

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let usage = """
    usage: ununu-rules validate <file> [--app-version X.Y.Z]
           ununu-rules match <file> [--home <path>] [--app-version X.Y.Z]
           ununu-rules keygen (--key-file <path> | --keychain)
           ununu-rules sign <rules.json> (--key-file <path> | --keychain)
           ununu-rules verify <rules.json> <rules.json.sig> --public-key <base64>
           ununu-rules check-update --cache-dir <path> [--force] [--base-url <https url>] [--app-version X.Y.Z]
    """
var arguments = Array(CommandLine.arguments.dropFirst())

@MainActor func takeFlag(_ name: String) -> Bool {
    guard let index = arguments.firstIndex(of: name) else { return false }
    arguments.remove(at: index)
    return true
}

@MainActor func takeOption(_ name: String) -> String? {
    guard let flag = arguments.firstIndex(of: name) else { return nil }
    guard flag + 1 < arguments.count else { fail(usage, code: 2) }
    let value = arguments[flag + 1]
    arguments.removeSubrange(flag...(flag + 1))
    return value
}

let appVersion = takeOption("--app-version") ?? "0.0.0"
let home = takeOption("--home")

// MARK: Signing commands

@MainActor func signingKey() -> (keyFile: String?, keychain: Bool) {
    let keyFile = takeOption("--key-file"), keychain = takeFlag("--keychain")
    guard (keyFile != nil) != keychain else { fail(usage, code: 2) }
    return (keyFile, keychain)
}

switch arguments.first {
case "keygen":
    let key = signingKey()
    guard arguments.count == 1, home == nil else { fail(usage, code: 2) }
    do {
        if let keyFile = key.keyFile {
            let publicKey = try RulesSigning.keygen(keyFile: URL(fileURLWithPath: keyFile))
            print("Private key written to \(URL(fileURLWithPath: keyFile).standardizedFileURL.path) (mode 0600)")
            print("Public key: \(publicKey)")
        } else {
            let pair = RulesSigning.generateKeyPair()
            try SigningKeychain.store(privateKey: pair.privateKey)
            print("Private key stored in the Keychain (\(SigningKeychain.service) / \(SigningKeychain.account))")
            print("Public key: \(pair.publicKey)")
        }
    } catch {
        fail("error: \(error)", code: 1)
    }
    exit(0)

case "sign":
    let key = signingKey()
    guard arguments.count == 2, home == nil else { fail(usage, code: 2) }
    let file = URL(fileURLWithPath: arguments[1])
    do {
        let privateKey = try key.keyFile.map { try String(contentsOfFile: $0, encoding: .utf8) } ?? SigningKeychain.privateKey()
        let publicKey = try RulesSigning.sign(rulesFile: file, privateKey: privateKey)
        print("Signed: \(file.standardizedFileURL.path).sig")
        print("Public key: \(publicKey)")
    } catch {
        fail("error: \(error)", code: 1)
    }
    exit(0)

case "verify":
    guard let publicKey = takeOption("--public-key"), arguments.count == 3, home == nil else { fail(usage, code: 2) }
    let valid = RulesSigning.verify(rulesFile: URL(fileURLWithPath: arguments[1]), signatureFile: URL(fileURLWithPath: arguments[2]),
                                    publicKey: publicKey)
    print(valid ? "Valid" : "Invalid")
    exit(valid ? 0 : 1)

case "check-update":
    let force = takeFlag("--force")
    let baseURL = takeOption("--base-url")
    guard let cacheDir = takeOption("--cache-dir"), arguments.count == 1, home == nil else { fail(usage, code: 2) }
    // The repository's rules/rules.json plays the bundled file: this tool runs from app/Packages/UnunuRules.
    let bundledURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../../rules/rules.json").standardizedFileURL
    guard let bundled = try? Data(contentsOf: bundledURL) else { fail("error: cannot read \(bundledURL.path)", code: 1) }
    var base = RulesUpdater.defaultBaseURL
    if let baseURL {
        guard let url = URL(string: baseURL), url.scheme?.lowercased() == "https" else { fail("error: --base-url must be https", code: 2) }
        base = url
    }
    let updater = RulesUpdater(cacheDirectory: URL(fileURLWithPath: cacheDir), bundledData: bundled, appVersion: appVersion,
                               baseURL: base)
    print("Outcome: \(await updater.checkForUpdate(force: force))")
    exit(0)

default:
    break
}
guard arguments.count == 2, ["validate", "match"].contains(arguments[0]) else { fail(usage, code: 2) }
let command = arguments[0]
if home != nil && command != "match" { fail(usage, code: 2) }

let url = URL(fileURLWithPath: arguments[1])
guard let data = try? Data(contentsOf: url) else { fail("error: cannot read \(url.path)", code: 1) }

let loaded: LoadResult
do {
    loaded = try RuleLoader.load(data: data, appVersion: appVersion)
} catch let error as RuleLibraryError {
    print("Invalid: \(url.standardizedFileURL.path)")
    switch error {
    case .invalid(let problems):
        print("\(problems.count) problem\(problems.count == 1 ? "" : "s"):")
        for problem in problems { print("  - \(problem)") }
    default:
        print(error.description)
    }
    exit(1)
} catch {
    print("Invalid: \(error)")
    exit(1)
}

func padded(_ text: String, _ width: Int) -> String {
    text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
}

if command == "validate" {
    let library = loaded.library
    print("Valid: \(url.standardizedFileURL.path)")
    print("Version:         \(library.version)")
    print("Min app version: \(library.minAppVersion ?? "none")")
    print("Never leftover:  \(library.neverLeftover.count)")
    print("Rules:           \(library.rules.count)")
    print("By category:")
    for category in RuleCategory.allCases {
        let count = library.rules.filter { $0.category == category }.count
        if count > 0 { print("  \(padded(category.rawValue, 12)) \(count)") }
    }
    print("By safety:")
    for safety in SafetyLevel.allCases {
        let count = library.rules.filter { $0.safety == safety }.count
        if count > 0 { print("  \(padded(safety.rawValue, 12)) \(count)") }
    }
    print("Skipped:         \(loaded.skippedRules.count)")
    for skipped in loaded.skippedRules { print("  \(skipped.id): \(skipped.reason)") }
    print("Unknown keys:    \(loaded.unknownKeys.count)")
    for key in loaded.unknownKeys { print("  \(key)") }
    exit(loaded.unknownKeys.isEmpty ? 0 : 1)
}

// match
let context = MatchContext(home: home.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser)
let report: MatchReport
do {
    report = try await RuleMatcher.matchAll(loaded.library, context: context) { ruleId in
        FileHandle.standardError.write(Data("matching \(ruleId)\n".utf8))
    }
} catch {
    fail("error: \(error)", code: 1)
}

let dateFormatter = ISO8601DateFormatter()
func gigabytes(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_000_000_000) }

print("Rules file: \(url.standardizedFileURL.path)")
print("Home:       \(context.home.path)")
print("Results:    \(report.results.count), \(gigabytes(report.results.reduce(0) { $0 + $1.allocatedSize })) in total (overlaps counted twice)")
let staleDays = Dictionary(loaded.library.rules.map { ($0.id, $0.inUse.staleDays) }, uniquingKeysWith: { first, _ in first })
func isStale(_ result: RuleMatchResult) -> Bool { result.isStale(staleDays: staleDays[result.ruleId] ?? 0, now: context.now) }
func days(since date: Date) -> Int { Int(context.now.timeIntervalSince(date) / 86_400) }

for result in report.results {
    var line = "  \(padded(result.ruleId, 24)) \(padded(gigabytes(result.allocatedSize), 9)) \(padded(String(result.allocatedSize), 13)) "
        + "\(padded(result.kind.rawValue, 6)) \(result.path)"
    if result.sharedElsewhereBytes > 0 { line += "  shared \(result.sharedElsewhereBytes)" }
    line += "  newest \(result.newestModification.map { dateFormatter.string(from: $0) } ?? "unknown")"
    if let project = result.projectPath {
        line += "  project \(project)"
        line += result.projectNewestModification.map { ", changed \(days(since: $0)) days ago" } ?? ", change date unknown"
    }
    if let matchedName = result.matchedName { line += "  matched \(matchedName)" }
    line += isStale(result) ? "  stale" : "  recent"
    if result.requiresAdmin { line += "  needs admin" }
    if !result.fullyReadable { line += "  not fully readable" }
    print(line)
}
print("By rule:")
for rule in loaded.library.rules {
    let matched = report.results.filter { $0.ruleId == rule.id }
    guard !matched.isEmpty else { continue }
    let bytes = matched.reduce(Int64(0)) { $0 + $1.allocatedSize }
    let shared = matched.reduce(Int64(0)) { $0 + $1.sharedElsewhereBytes }
    print("  \(padded(rule.id, 24)) \(padded(String(matched.count), 5)) \(padded(gigabytes(bytes), 9)) \(padded(String(bytes), 13)) "
        + "stale \(matched.filter(isStale).count)\(shared > 0 ? "  shared \(shared)" : "")")
}
print("Unsupported rules (\(report.unsupportedRuleIds.count)): \(report.unsupportedRuleIds.joined(separator: ", "))")
print("Overlaps (\(report.overlaps.count)):")
for overlap in report.overlaps {
    print("  \(overlap.innerRuleId) \(overlap.innerPath) is inside \(overlap.outerRuleId) \(overlap.outerPath)")
}
print("Errors (\(report.errors.count)):")
for error in report.errors { print("  \(error.ruleId): \(error.message)") }
print(String(format: "Duration:   %.2f s", report.duration))
