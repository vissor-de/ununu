# Scripts

Run them from the repository root.

- `swift scripts/generate-colors.swift` turns design/tokens.json into the app's colour sets and app/Ununu/Design/Palette.swift.
- `node scripts/generate-brand-marks.mjs` imports the Simple Icons and Iconify marks that app/Ununu/ItemIcons/RuleIcons.swift uses, at pinned versions, with their licence notices. See BRAND-SOURCES.md.
- `scripts/build-release.sh [version] [build]` builds a Release signed with Vissor's certificate into release/Ununu.app. Only the maintainers need it; see CONTRIBUTING.md "Release builds".
- `scripts/build-dmg.sh [app]` packs release/Ununu.app into a signed release/Ununu-<version>.dmg with the background from design/dmg/. See CONTRIBUTING.md "Release builds".
