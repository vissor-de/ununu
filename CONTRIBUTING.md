# Contributing to Ununu

Thank you for helping. Ununu removes files from people's Macs, so every change is held to one standard: it must never remove or expose something it should not. This guide explains how to build and test, how the project is laid out, the safety principles a change must keep, and how to add a rule.

Bugs and rule requests go to [Issues](https://github.com/vissor-de/ununu/issues); changes come as [pull requests](https://github.com/vissor-de/ununu/pulls). To report a security problem, do not open an issue. See [SECURITY.md](SECURITY.md).

## Building and testing

You need macOS 14 or later, Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

### The app

Never edit `Ununu.xcodeproj` by hand: change `app/project.yml` and run `xcodegen generate` in `app` again. The project builds with Swift 6 and strict concurrency checking, and a change adds no warnings.

To see onboarding again, run the app with the launch argument `-resetOnboarding YES` (Xcode: Product > Scheme > Edit Scheme > Run > Arguments). It clears `onboardingCompleted`, `scanWithoutFullDiskAccess` and `onboardingStep`.

For a signed build on your own Mac, open the generated project, choose your team under Signing & Capabilities and build. The generated project is not committed, so your team never ends up in the repository. Release builds are signed by the maintainers (see Release builds).

### Tests

CI ([.github/workflows/ci.yml](.github/workflows/ci.yml)) runs exactly these commands, in this order, from the repository root, on a `macos-26` runner with Xcode 26.6 (Swift 6.3). Every compiler warning is an error, and tests tagged `.system` are left out:

```sh
export UNUNU_SKIP_SYSTEM_TESTS=1

for package in UnunuScan UnunuRules UnunuSafety UnunuActions UnunuFixtures; do
  (cd app/Packages/$package &&
    swift build --build-tests -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors -Xcc -Werror &&
    swift test --skip-build) || break
done

(cd app/Packages/UnunuRules &&
  swift run -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors -Xcc -Werror \
    ununu-rules validate ../../../rules/rules.json)

cd app
xcodegen generate
xcodebuild -project Ununu.xcodeproj -scheme Ununu -destination 'platform=macOS' -derivedDataPath build \
  -configuration Debug CODE_SIGNING_ALLOWED=NO \
  SWIFT_STRICT_CONCURRENCY=complete OTHER_SWIFT_FLAGS='$(inherited) -strict-concurrency=complete' \
  SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES \
  build-for-testing
xcodebuild -project Ununu.xcodeproj -scheme Ununu -destination 'platform=macOS' -derivedDataPath build \
  -configuration Debug CODE_SIGNING_ALLOWED=NO \
  test-without-building
```

Between the rule check and the app, CI also checks `rules/rules.json` against `rules/schema.json` with Python's `jsonschema`.

Tests that need this Mac's real state carry `.tags(.system), .unlessSystemSkipped`: they run real tools (`git`, `hdiutil`, `tail`, `/bin/sleep`, `/bin/echo`) or read the live process list, open files, volumes and snapshots. `swift test` cannot filter by tag, so `.unlessSystemSkipped` leaves a test out when `UNUNU_SKIP_SYSTEM_TESTS` is `1`; the tag lets an Xcode test plan leave the same tests out. A new system test gets both. The app tests have no system tests.

Before a pull request, also run the system tests on your Mac: run the same commands without the variable (`unset UNUNU_SKIP_SYSTEM_TESTS`, or open a new shell). A system test that is skipped says why in the test output.

### Release builds

Releases are signed with Vissor's own certificate, "Vissor Ununu Signing". macOS keeps Full Disk Access for an app by its signature, so every release is signed with the same certificate, and people keep Full Disk Access when they update. Contributors don't need the certificate: Debug builds sign ad hoc and CI does not sign at all.

The maintainers build a release with:

```sh
scripts/build-release.sh 1.0.0 1
```

The version and build number are optional; without them the script uses `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` from `app/project.yml`. It generates the project, builds the Release configuration into `release/Ununu.app` (not committed), checks the signature with `codesign --verify --deep --strict` and prints the designated requirement. Without the certificate in the keychain it stops and says so.

Then they pack it into a disk image:

```sh
scripts/build-dmg.sh
```

It takes the app (default `release/Ununu.app`) and writes `release/Ununu-<version>.dmg`, with the version from the app's Info.plist. It needs [create-dmg](https://github.com/create-dmg/create-dmg) (`brew install create-dmg`). The window shows the background from `design/dmg/` (`background.png` and `background@2x.png`, combined into one Retina-aware image) with Ununu on the left and an Applications link on the right. The disk image is signed with the same certificate, and the script prints its size and SHA-256 checksum. create-dmg arranges the window through Finder, so macOS may ask once whether your terminal may control Finder.

### Generated files

- After changing `design/tokens.json`, run `swift scripts/generate-colors.swift` from the repository root. It rewrites the colour sets in `app/Ununu/Resources/Assets.xcassets/Colors` and `app/Ununu/Design/Palette.swift`.
- After changing a brand mark in `app/Ununu/ItemIcons/RuleIcons.swift`, run `node scripts/generate-brand-marks.mjs` from the repository root and update [BRAND-SOURCES.md](BRAND-SOURCES.md). Marks are imported at pinned versions, never drawn by hand.

## Project structure

```
ununu/
  app/
    project.yml         XcodeGen spec (the Xcode project is generated, not committed)
    Ununu/              SwiftUI app target
    UnunuTests/         app tests
    Packages/
      UnunuScan/        scan engine
      UnunuRules/       rule model, loader, matchers, the command allowlist, the ununu-rules tool
      UnunuSafety/      deny list, in-use checks, the final guard
      UnunuActions/     clean plan, tool commands, Trash, direct delete, history
      UnunuFixtures/    a fake home folder for tests (not in the app)
  rules/
    rules.json          the rule library, bundled into the app
    schema.json         JSON Schema for rules.json
  docs/                 product, engine, rule, safety and design documents
  design/               design tokens, mockups and brand files
  scripts/              generators for colours and brand marks
```

Names follow one convention. A `…Model` is pure data and logic with no I/O (`CleanableModel`, `MapModel`); `AppModel` is the one exception, the root object the window and menus share. A `…Controller` is a main-actor `@Observable` class that owns one area's state and its background work (`ScanController`, `MapController`, `HistoryController`, `LargeFilesController`). A `…Store` keeps something on disk or in UserDefaults (`SettingsStore`, `HistoryStore`), and a `…Monitor` polls one system reading (`FreeSpaceMonitor`). Each file is named after the main type it holds; an extension of a type in its own file is `Type+Topic.swift`.

Tests never touch the real home folder, the network, or run a real cleanup command: they use UnunuFixtures and temporary folders. The app tests run AppModel and ScanController with a fake `ScanEngine`. Tests that need a real system tool or this Mac's real state carry the `.system` tag (see Tests).

The documents in `docs/` describe how each part works. Read [docs/03-rule-library.md](docs/03-rule-library.md) and [docs/04-safety-model.md](docs/04-safety-model.md) before changing rules or anything that removes files.

## Safety principles

A change must keep all of these. If it cannot, open an issue first and explain why.

1. **The deny list is code, not data.** Protected locations live in `SafetyGuard` (UnunuSafety) and are checked right before every removal. A rule or a rules update must never be able to widen what can be removed.
2. **Only allowlisted commands run.** A tool command must match an entry in the compiled allowlist (`AllowedCommands` in UnunuRules) with its exact arguments, run from an expected install folder, without a shell and with a fixed environment. Do not add a command that can remove installed software or user data.
3. **Check again right before acting.** The final check (deny list, in-use state, modification dates) runs immediately before each item, never from a cached decision.
4. **Trash first.** Direct delete is only for `rebuildable` items. A Trash move that fails is reported, never turned into a delete. No symlink is followed on the way.
5. **Never guess.** When Ununu cannot read something fully, or git cannot say whether a file is tracked, the item is left alone.
6. **Be honest in the interface.** Sizes are measured, not invented, and the text says exactly what happens and what stays.
7. **Nothing leaves the Mac.** No analytics and no account. Version 1.0.0 makes no network calls; the signed rules check and app updates that arrive later will be the only ones.

Every safety behaviour has a test. A change to a safety behaviour comes with a test that fails without it.

## Writing a rule

A rule describes one kind of data: where it lives, what it is, how safe it is to remove and how to remove it. The full field reference is [docs/03-rule-library.md](docs/03-rule-library.md), and [rules/schema.json](rules/schema.json) is the formal definition.

1. **Find evidence.** The rule's `source` must be an official page from the tool's maker that describes the folder. Where none exists, say so in the pull request and give the best evidence you have, such as the tool's own source code.
2. **Choose the safety level** from [docs/04-safety-model.md](docs/04-safety-model.md). When in doubt, choose `review`. A folder that may hold anything the user made or edited, such as local history, settings or downloads the user chose, is not `safe`.
3. **Choose the removal method.** Prefer the tool's own command when it is in the allowlist, then the Trash. A new command needs a change to the allowlist in code, with tests, and its own review.
4. **Write `explain` and `after`** in plain words: what the folder holds, and exactly what happens after it is removed and what stays.
5. **Add the rule's icon mapping** in `app/Ununu/ItemIcons/RuleIcons.swift`. A test fails when a rule has none.
6. **Add a fixture** when the rule matches something new: `UnunuFixtures` builds a fake home folder, and its manifest says what every item is and what the tests expect. Add a case for anything the rule must never match.
7. **Bump the rules version** in `rules.json`.
8. **Validate:**

   ```sh
   cd app/Packages/UnunuRules
   swift run ununu-rules validate ../../../rules/rules.json
   swift run -c release ununu-rules match ../../../rules/rules.json --home <fixture folder>
   ```

   `validate` prints every problem, including unknown keys, and exits 1 when the file is not valid. `match` shows what the rules find in a folder, read-only.

## Command-line tools

The packages include read-only tools for checking behaviour on a real Mac:

- `swift run ununu-fixtures <path>` and `swift run ununu-fixtures --remove <path>` in `app/Packages/UnunuFixtures` build or remove a fake home folder. `<path>` must not exist or must be empty. `--remove` only deletes folders that contain the `.ununu-fixture` marker.
- `swift run -c release ununu-scan <path> [--depth N]` in `app/Packages/UnunuScan` measures a folder. It stays on one volume, so a whole-disk scan starts at `/System/Volumes/Data`. Also `--info <path>`, `--overview`, `--cache-test` and `--fda`.
- `swift run ununu-rules validate <file>` and `swift run -c release ununu-rules match <file> [--home <path>]` in `app/Packages/UnunuRules` check a rules file and show its matches.
- `swift run -c release ununu-safety audit <rules.json> [--home <path>]` and `... inuse <rules.json>` in `app/Packages/UnunuSafety` ask the safety guard and the in-use checks about every match.
- `swift run -c release ununu-actions plan <rules.json> [--home <path>] [--runtimes]` in `app/Packages/UnunuActions` builds a clean plan and dry-runs it. It never executes anything. `swift run ununu-actions fixture-demo` runs a real clean inside a temporary fixture only, and `swift run ununu-actions history` prints the clean history.

Rule updates are signed with Ed25519 (`ununu-rules keygen`, `sign` and `verify`). Only the maintainers sign releases, and the private key never goes into the repository. `swift run ununu-rules check-update --cache-dir <path> [--force] [--base-url <https url>] [--app-version X.Y.Z]` runs the same update check the app will run, into a folder you choose. It is the only part of the project that contacts ununu.app, and it finds nothing to accept while no trusted key ships, as in 1.0.0.

## Versioning

- The app follows [semantic versioning](https://semver.org): MAJOR.MINOR.PATCH, set as `MARKETING_VERSION` in `app/project.yml`, with the build number in `CURRENT_PROJECT_VERSION`. The app reads both from its bundle and never hard-codes them.
- The rule library has its own version in `rules/rules.json`. Bump it with every rule change.
- Every release gets a git tag `vX.Y.Z` and an entry in [CHANGELOG.md](CHANGELOG.md). Changes collect under the next version's entry, marked unreleased, until the release.

## Pull request checklist

- [ ] The change does one thing, and the description says why.
- [ ] The commands in Tests pass with no warnings, and so do the `.system` tests on your Mac.
- [ ] Safety behaviour changes come with tests.
- [ ] For rules: `ununu-rules validate` passes, the source is an official page (or the pull request says why there is none), the safety level is justified, the rules version is bumped and RuleIcons has an entry.
- [ ] Interface text is plain, precise English.
- [ ] No personal data, paths from your own Mac, secrets or build output in the diff.
- [ ] New files carry the SPDX header (`SPDX-License-Identifier: GPL-3.0-or-later`).

By contributing, you agree that your contribution is licensed under the GNU General Public License, version 3 or later, and you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
