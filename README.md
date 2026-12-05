# Ununu

[![CI](https://github.com/vissor-de/ununu/actions/workflows/ci.yml/badge.svg)](https://github.com/vissor-de/ununu/actions/workflows/ci.yml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)

Ununu is a free, open source Mac app that shows where your disk space went, explains each item in plain words, and frees space without breaking anything.

<p>
  <img src="docs/images/Overview.png" alt="Overview: the space Ununu can free, by category" width="32%">
  <img src="docs/images/Cleanable.png" alt="Cleanable: every item with its tag, size and an explanation" width="32%">
  <img src="docs/images/Review.png" alt="Review: what will happen to each item before anything runs" width="32%">
</p>

## What it cleans

Caches and build output that tools make again on their own: package manager caches (npm, pnpm, Yarn, pip, CocoaPods, Gradle and more), Xcode build data and old simulator runtimes, stale `node_modules` in projects you have not touched for a while, browser and app caches, downloaded AI models, old installers in Downloads, and files left behind by apps you removed. The full list is the rule library, [rules/rules.json](rules/rules.json), and every rule names its source.

## How it decides

Every item carries one of four tags:

- **Safe**: a cache or temporary data that its app makes again on its own. Selected for you.
- **Rebuildable**: you get it back with one command, such as `npm install`. Selected when the project has not changed for a while.
- **Review**: probably not needed, but only you can know, such as an installer or a backup. Never selected for you; you tick each one.
- **Never**: shown and explained, but Ununu never removes it.

## Safety

- **A list Ununu never touches**, compiled into the app and checked right before every removal: your documents and photos, Mail and Messages, Keychains and password managers, iCloud Drive, `.ssh`, files that git tracks, the system volume, and more. A bad rule update cannot change it. See [docs/04-safety-model.md](docs/04-safety-model.md).
- **An exact command allowlist.** Where a tool has its own cleanup command, Ununu runs it, but only commands compiled into the app with their exact arguments, such as `npm cache clean --force`. A rule that names any other command is rejected.
- **In-use checks.** Nothing is removed while its app or tool is running or while it changed recently, and the check runs again right before each item.
- **Trash and Put back.** Most items go to the Trash, and History can put them back. Only rebuildable folders with very many small files, such as `node_modules`, are deleted directly, and Review says so before you start.
- **Measured results.** Ununu reads the free space on your disk before and after a clean and shows what really changed, not an estimate.

## Privacy

Nothing about your files leaves your Mac. There is no account and no analytics. Version 1.0.0 makes no network calls: its rules are built in. Signed rule updates and app updates arrive with a later version, and they will send nothing about you or your Mac.

## Install

Download Ununu from [ununu.app](https://ununu.app). [CHANGELOG.md](CHANGELOG.md) lists what each version changes. If macOS asks whether to open it, [How to open Ununu](https://ununu.app/open) shows the steps.

### Build from source

You need macOS 14 or later, Xcode 26 or later (the app icon is an Icon Composer file; development uses Xcode 27.2) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

Clone this repository, then build from its folder:

```sh
git clone https://github.com/vissor-de/ununu.git
cd ununu
brew install xcodegen
cd app
xcodegen generate
open Ununu.xcodeproj
```

Then choose the Ununu scheme and press Run. The Xcode project is generated from `app/project.yml` and is not part of the repository. [CONTRIBUTING.md](CONTRIBUTING.md) "Tests" lists the exact commands CI runs for the app and every package, UnunuFixtures included.

## Writing a rule

A rule is a short JSON entry: where the data lives, what it is, how safe it is to remove, and how to remove it. [CONTRIBUTING.md](CONTRIBUTING.md) explains how to write one, test it against a fake home folder and validate it, and what a rule pull request needs.

## Problems and ideas

Report a bug or ask for a rule in [Issues](https://github.com/vissor-de/ununu/issues). A security problem goes through [SECURITY.md](SECURITY.md), never a public issue.

## Licence and trademarks

Ununu is free software under the GNU General Public License, version 3 or later (GPL-3.0-or-later). See [LICENSE](LICENSE).

Bundled third-party material keeps its own licence: the Geist font (SIL Open Font License 1.1), Tabler Icons (MIT), Simple Icons and the Iconify "SVG Logos" set (CC0). [BRAND-SOURCES.md](BRAND-SOURCES.md) lists every brand mark and where it comes from.

Product names and logos are trademarks of their owners. Ununu uses them only to identify the tools it cleans up after, is not affiliated with any of them, and the GPL does not cover them.

Ununu is made by Vissor.
