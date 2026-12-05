// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

/// Public keys allowed to sign rule library updates: base64 of the raw 32-byte Ed25519 public key.
///
/// Empty means updates are disabled and the app uses only the bundled rules.json. The real public key is added here
/// once it exists (`ununu-rules keygen`). More than one key allows key rotation: ship the new key next to the old one,
/// start signing with the new key, then drop the old one in a later release.
public enum TrustedKeys {
    public static let rules: [String] = []
}
