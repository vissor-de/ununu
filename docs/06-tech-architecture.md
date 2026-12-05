# 06 Tech architecture

## Platform

- Native macOS app, Swift 6 and SwiftUI. No Electron, no web views.
- Minimum macOS: macOS 14 Sonoma or later (modern SwiftUI and the Observation framework), `deploymentTarget` in app/project.yml.
- Universal binary (Apple Silicon and Intel), with the hardened runtime on.
- Not sandboxed. A disk cleaner needs access outside a sandbox, which also means no Mac App Store. Distribution is a signed and notarized DMG.

## Repository layout

```
ununu/
  app/
    project.yml         XcodeGen spec (the Xcode project is generated, not committed)
    Ununu/              SwiftUI app target (views, view models, app lifecycle)
    UnunuTests/         app tests
    Packages/
      UnunuScan/        scan engine (02)
      UnunuRules/       rule model, loader, matchers, signature check, the command allowlist, the ununu-rules tool (03)
      UnunuSafety/      deny list, in-use checks, staleness, the final guard (04)
      UnunuActions/     clean plan, tool commands, Trash, direct delete, history log (04)
      UnunuFixtures/    a fake home folder for tests (not in the app)
  rules/
    rules.json          source of truth for the rule library
    schema.json         JSON schema for validating rules
  docs/                 product, engine, rule, safety and design documents (this folder)
  design/               design tokens, mockups and the finished app icons
  scripts/
    generate-colors.swift      design/tokens.json to colour sets and Palette.swift
    generate-brand-marks.mjs   brand marks at pinned versions (BRAND-SOURCES.md)
  BRAND-SOURCES.md      where every brand mark comes from
```

Planned, not in the repository yet: `rules/rules.json.sig` (written by `ununu-rules sign` once rule updates ship; the private key stays in the Keychain), the marketing site (07) and `scripts/release.sh`.

Each package has its own unit tests. The UI depends on the packages, never the other way round.

## Key modules

- UnunuScan: fast directory walking with `getattrlistbulk(2)`, allocated sizes (`ATTR_FILE_ALLOCSIZE`), hard-link dedupe by `(device, inode)`, volume capacity readings, snapshot listing, scan cache on disk.
- UnunuRules: `Rule` model matching the JSON in 03, loader (bundled file plus fetched file), Ed25519 signature check with CryptoKit, matchers for `path`, `dirname`, `leftover`, `filetype`.
- UnunuSafety: hard deny list (compiled into the app, not in rules), process and app in-use checks, staleness checks, final pre-removal guard called by every action.
- UnunuActions: runs only the allowlisted tool commands with a fixed PATH, Trash via `FileManager.trashItem`, direct delete for rebuildable folders, clean order, history log, and the `ununu-actions plan` dry run.

## Data stored on the Mac

All in `~/Library/Application Support/Ununu/`:
- `last-scan.plist`: last scan result for instant startup (binary property list).
- `history.json`: past cleans.
- `rules-cache.json` and `rules-cache.json.sig`: last valid downloaded rules and their signature.
- `rules-update-state.json`: when rules were last checked for an update and whether that check succeeded.
- Settings in `UserDefaults`.

No database needed in v1.

## Network

Version 1.0.0 makes no outgoing requests. Both of these arrive with a later version, and they will be the only ones, both to ununu.app:
1. Rules file, only when the user presses Check now (at most once a day after a successful check): `https://ununu.app/rules/v1/rules.json` and `rules.json.sig`. Off while `TrustedKeys.rules` is empty (`AppFeatures.ruleUpdates`), which it is in 1.0.0.
2. App updates through Sparkle 2: `https://ununu.app/appcast.xml`, updates signed with Sparkle's EdDSA key. Planned: not in version 1.0.0, which hides the App updates setting (`AppFeatures.appUpdates`). App updates arrive with a later version.

No analytics, no crash reporting service in v1. If crash reports are wanted later, they are opt-in and documented on the privacy page.

## Permissions

- Full Disk Access: requested through onboarding (05), detected by reading a protected path.
- Automation or Accessibility: not needed. Quitting an app uses `NSRunningApplication.terminate()`.
- Admin rights: not used in 1.0.0 (see 04). A privileged helper via `SMAppService` is the planned path for a later version.

## Signing and release

Today, without an Apple Developer Program membership:

1. Every release is signed with one self-signed certificate, "Vissor Ununu Signing", with hardened runtime on and no timestamp. macOS keeps Full Disk Access by the app's signature, so the same certificate keeps it across updates.
2. `scripts/build-release.sh [version] [build]` builds the Release configuration into `release/Ununu.app`, verifies the signature and prints the designated requirement (CONTRIBUTING.md "Release builds").
   `scripts/build-dmg.sh` then packs it into `release/Ununu-<version>.dmg` with create-dmg and the background from `design/dmg/`, and signs the disk image with the same certificate.
3. Gatekeeper does not accept a self-signed app, so the first launch needs the user's OK in System Settings > Privacy & Security.

With a membership later: a Developer ID Application certificate, `xcrun notarytool submit --wait` and `xcrun stapler staple`, a DMG built with `hdiutil` (or `create-dmg`), signed and notarized as well, uploaded to ununu.app with an updated `appcast.xml`. Moving to Developer ID changes the signature, so people grant Full Disk Access once more after that update. Credentials stay in the macOS Keychain, never in the repo.

## App icon

The full-bleed backgrounds and the symbol alone as SVG live once, in app/Ununu/AppIcon.icon/Assets, which the app builds from; the Ununu symbol the app shows elsewhere is app/Ununu/Resources/Assets.xcassets/UnunuSymbol.imageset. design/app-icon/ holds only the finished icons on the macOS grid (824 pt tile, radius 185, centred on a transparent 1024 canvas). Two variants: light is the lavender tile with the ink symbol, dark is the ink tile with the white symbol. In both the symbol is 72% of the tile width, centred (it was 54%, too small next to other Dock icons). The backgrounds use the more saturated lavender, sky and peach of design/tokens.json.

- The one source is app/Ununu/AppIcon.icon, an Icon Composer document with two groups. The background group holds background-light-1024.png, with background-dark-1024.png as its dark appearance. The foreground group holds symbol-ink.svg, with symbol-white.svg as its dark appearance, scaled to 72% of the tile width and centred (the same layer position in every appearance, the tinted one included). Glass shadow, translucency and specular are off. It is in the app target's resources and is the app icon (ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon).
- macOS 26 and newer show the light or the dark variant with the system appearance.
- macOS 14 and 15 show the icon actool renders from the .icon (the light variant, with the system's tile, rim and shadow). actool ignores an AppIcon.appiconset of the same name, so there is none.

## Testing

- Unit tests per package, with a fixture folder tree generator (fake node_modules, hard links, a fake pnpm store, fake leftovers) so the scan and rules can be tested without touching real data.
- The app has no dry run mode. The dry run is the read-only command-line tool `swift run -c release ununu-actions plan <rules.json> [--home <path>] [--runtimes]` in app/Packages/UnunuActions: it builds the clean plan for this Mac and calls the final check on every item, and never runs a command or removes anything.
- Before each release: `ununu-actions plan` on the maintainer's own Mac, then a real clean in the app.
