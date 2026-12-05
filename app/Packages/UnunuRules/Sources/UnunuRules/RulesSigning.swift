// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CryptoKit
import Darwin
import Foundation

/// Ed25519 signatures for rule library files.
///
/// `rules.json.sig` holds one line: the base64 of the signature over the exact bytes of `rules.json`. Keys are base64
/// of the raw 32-byte representation.
public enum RulesSigning {
    public enum SigningError: Error, Equatable, CustomStringConvertible {
        case keyFileExists(String)
        case writeFailed(String)
        case badPrivateKey
        case invalidLibrary(String)

        public var description: String {
            switch self {
            case .keyFileExists(let path): "\(path) already exists. Nothing was written."
            case .writeFailed(let message): "Could not write: \(message)"
            case .badPrivateKey: "The private key is not base64 of a raw 32-byte Ed25519 key."
            case .invalidLibrary(let message): message
            }
        }
    }

    // MARK: Keys

    /// A new key pair, both base64 of the raw representation.
    public static func generateKeyPair() -> (privateKey: String, publicKey: String) {
        let key = Curve25519.Signing.PrivateKey()
        return (key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())
    }

    public static func privateKey(base64: String) throws -> Curve25519.Signing.PrivateKey {
        guard let raw = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { throw SigningError.badPrivateKey }
        return key
    }

    public static func publicKey(ofPrivateKey base64: String) throws -> String {
        try privateKey(base64: base64).publicKey.rawRepresentation.base64EncodedString()
    }

    /// Creates a key pair, writes the private key to `keyFile` with mode 0600 (never over an existing file) and
    /// returns the public key.
    public static func keygen(keyFile: URL) throws -> String {
        let pair = generateKeyPair()
        try writeNew(Data((pair.privateKey + "\n").utf8), to: keyFile.path, mode: 0o600)
        return pair.publicKey
    }

    // MARK: Signing and checking

    /// The signature file's text: base64 and a newline.
    public static func signature(for data: Data, privateKey base64: String) throws -> String {
        try privateKey(base64: base64).signature(for: data).base64EncodedString() + "\n"
    }

    /// True when `signatureText` is a valid signature of `data` by any of `publicKeys`.
    public static func verify(_ data: Data, signatureText: String, publicKeys: [String]) -> Bool {
        guard let signature = Data(base64Encoded: signatureText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return publicKeys.contains { base64 in
            guard let raw = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return false }
            return key.isValidSignature(signature, for: data)
        }
    }

    /// Checks the file with RuleLoader (an invalid file is refused and no signature is written), then writes
    /// `<file>.sig` next to it. Returns the public key that signed it. A file whose minAppVersion is above any
    /// running app is still checked in full: it is loaded as that app version.
    @discardableResult
    public static func sign(rulesFile: URL, privateKey: String) throws -> String {
        let data = try Data(contentsOf: rulesFile)
        do {
            _ = try RuleLoader.load(data: data, appVersion: "0.0.0")
        } catch RuleLibraryError.requiresNewerApp(let required, _) {
            do {
                _ = try RuleLoader.load(data: data, appVersion: required)
            } catch {
                throw SigningError.invalidLibrary(String(describing: error))
            }
        } catch {
            throw SigningError.invalidLibrary(String(describing: error))
        }
        let text = try signature(for: data, privateKey: privateKey)
        let signatureFile = rulesFile.path + ".sig"
        try writeAtomically(Data(text.utf8), to: signatureFile, mode: 0o644)
        return try publicKey(ofPrivateKey: privateKey)
    }

    public static func verify(rulesFile: URL, signatureFile: URL, publicKey: String) -> Bool {
        guard let data = try? Data(contentsOf: rulesFile),
              let signature = try? String(contentsOf: signatureFile, encoding: .utf8) else { return false }
        return verify(data, signatureText: signature, publicKeys: [publicKey])
    }

    // MARK: Files

    /// O_EXCL: fails when anything exists at `path`.
    fileprivate static func writeNew(_ data: Data, to path: String, mode: mode_t) throws {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard fd >= 0 else {
            if errno == EEXIST { throw SigningError.keyFileExists(path) }
            throw SigningError.writeFailed("\(path): \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }
        try writeAll(data, fd: fd, path: path)
        fchmod(fd, mode)
    }

    /// A temporary file in the same folder, then rename. The temporary file is removed on failure.
    static func writeAtomically(_ data: Data, to path: String, mode: mode_t) throws {
        let folder = (path as NSString).deletingLastPathComponent
        let temp = (folder.isEmpty ? "." : folder) + "/.\((path as NSString).lastPathComponent)-\(UUID().uuidString).tmp"
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard fd >= 0 else { throw SigningError.writeFailed("\(temp): \(String(cString: strerror(errno)))") }
        do {
            try writeAll(data, fd: fd, path: temp)
            fchmod(fd, mode)
            guard fsync(fd) == 0 else { throw SigningError.writeFailed("\(temp): \(String(cString: strerror(errno)))") }
            close(fd)
        } catch {
            close(fd)
            unlink(temp)
            throw error
        }
        if rename(temp, path) != 0 {
            let message = String(cString: strerror(errno))
            unlink(temp)
            throw SigningError.writeFailed("\(path): \(message)")
        }
    }

    private static func writeAll(_ data: Data, fd: Int32, path: String) throws {
        var failure: String?
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }  // empty data: nothing to write
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, base + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failure = String(cString: strerror(errno))
                    return
                }
                offset += written
            }
        }
        if let failure { throw SigningError.writeFailed("\(path): \(failure)") }
    }
}
