# 01 Product brief

## What Ununu is

Ununu is a free macOS app that finds out where disk space went, explains every item in plain words, and frees space without breaking anything. It is published by Vissor as a free app for the community. Download as a signed DMG from ununu.app.

## The problem

Mac disks fill up silently. Caches, package managers, build folders, simulators, installers and leftovers of uninstalled apps grow until the disk is full. Finding them means Terminal commands and guesswork. Existing cleaners are paid, vague about what they delete, or both.

Ununu was born from a real session: a 500 GB Mac went from 19 GB to 83 GB free by hand, over an hour of Terminal work. Every step followed the same pattern, and that pattern is the product.

## The core loop

1. Scan: measure where space really is, with correct numbers.
2. Recognize: match every big item to a known rule (npm cache, node_modules, Xcode build data, leftover of an uninstalled app, installer in Downloads).
3. Explain: say what it is, whether it is safe, and what happens after removing it.
4. Protect: skip anything in use or touched recently.
5. Clean: remove with the safest method, show the real space gained.

## Who it is for

Primary: people who build things on a Mac. Developers, designers, creators. They have node_modules, Docker, Xcode, Adobe, 3D tools, AI tools, and the most hidden junk.

Secondary: every Mac user with a full disk. The app must be fully understandable without knowing what a cache is.

## Principles

- Free forever. No paid tier, no upsell, no "pro" unlock.
- Trust first. Nothing is removed without the user seeing what it is. Trash by default. Numbers never lie.
- Explain, don't hide. Every item has a plain-language explanation and a safety level.
- Nothing leaves the Mac. No accounts, no telemetry, no tracking. Version 1.0.0 makes no network calls at all. Signed rule updates and app updates arrive with a later version, and they will be the only network calls.
- Native and fast. SwiftUI, feels like part of macOS, scans a 500 GB disk in seconds to a minute.
- Knows modern tools. The rule library covers developer and creative tools that classic cleaners ignore.

## What Ununu is not

- Not a system "optimizer". No RAM cleaning, no speed boosting claims, no antivirus.
- Not a background agent that deletes on its own. The user always confirms a clean.
- Not a duplicate photo finder or a file manager.

## Success criteria for v1

- A user with a full disk gets a clear answer to "where did my space go" within one minute of opening the app.
- Every folder over 100 MB can be found: in Cleanable when a rule recognizes it, otherwise in the Space map and, for single files, in Large files. A separate group for big items no rule recognizes is planned.
- No reported case of Ununu breaking a project or app.
- The space shown as freed matches the real change in free disk space.

## Brand and design

Name: Ununu. Domain: ununu.app. Brand, identity, typefaces and design tokens are defined by the maintainer in the design phase. These documents describe structure and behaviour only.

## Decided

- Open source under the GNU General Public License, version 3 or later (GPL-3.0-or-later). Code and rule library are public on GitHub: https://github.com/vissor-de/ununu.
- macOS 14 Sonoma or later, as a universal binary (Apple Silicon and Intel) with the hardened runtime.
- Admin-level cleaning (system folders) is not in version 1.0.0: those items show the Terminal command instead (see 04).
- English only at launch.

## Still open

- Apple Developer Program membership (needed to sign and notarize the DMG).
