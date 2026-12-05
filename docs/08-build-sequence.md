# 08 Build sequence

The order in which Ununu was built, one small step at a time, with the status of each step for version 1.0.0. Done means the step is in this repository; Planned means it is not built yet.

Design came before UI building: the engine work came first, and the app UI was built once the designs were ready.

## Decisions
- Visual design of the app: done (design/). The site design is not in this repository.
- Minimum macOS version: decided, macOS 14 or later.
- Admin cleaning: decided, not in 1.0.0; a later version.
- Apple Developer Program membership: still open.

## Foundation
1. Create the repository layout from 06, Xcode project, empty Swift packages with test targets, README. Done.
2. Fixture generator: a Swift package (app/Packages/UnunuFixtures) that builds a fake home folder with projects, node_modules, a pnpm-style store with hard links, caches, leftovers and installers, for tests. Done.

## Scan engine
3. Fast directory walker with allocated sizes and single-volume rule, with tests. Done.
4. Hard-link dedupe, volume capacity readings, snapshot listing, with tests. Done.
5. Overview grouping (areas from 05) and scan cache on disk. Done.
6. Full Disk Access detection. Done.

## Rules, safety, actions
7. Rule model, JSON schema, loader for the bundled file. Done.
8. Matchers: path and filetype. Done.
9. Matchers: dirname with markers and staleness. Done.
10. Matcher: leftovers of uninstalled apps, with the never-a-leftover allowlist. Done.
11. Safety package: hard deny list, in-use checks (apps and processes), final guard. Done.
12. Actions: tool commands from the compiled allowlist with a fixed PATH, Trash, direct delete, clean order, dry run (`ununu-actions plan`). Done.
13. History log and measured gain. Done.
14. Write the launch rule library in `rules/rules.json` (all rules from 03), validated against the schema. Done.
15. Rules fetching with Ed25519 signature check, plus `ununu-rules sign`. Done; fetching stays off in 1.0.0 while no trusted key ships.

## App UI (after design)
16. App shell: window, sidebar, free-space indicator, navigation. Done.
17. Onboarding with live Full Disk Access detection. Done.
18. Overview screen. Done.
19. Cleanable screen and item detail. Done.
20. Review and clean, progress, done screens. Done.
21. Space map. Done.
22. Large files. Done.
23. History with put back. Done.
24. Settings. Done.
25. Empty, edge and error states. Done.

## Release
26. Sparkle 2 integration and appcast. Planned.
27. Release script (`scripts/release.sh`): sign, notarize, staple, DMG. Planned; the script does not exist yet.
28. First full real-world test on the maintainer's Mac (dry run, then real clean). Planned.

## Site
29. ununu.app site scaffold on Cloudflare with the page structure from 07. Planned; the site is not in this repository.
30. Generated "What Ununu cleans" page from rules.json. Planned; the site is not in this repository.
31. Download page, changelog, privacy, imprint, deploy. Planned; the site is not in this repository.

## After launch (planned)
- Menu bar free-space indicator.
- Admin cleaning through a privileged helper.
- German localization.
- An "Unrecognized" group for big items no rule matches, and new rules from what it finds.
