# 03 Rule library

The rule library is the heart of Ununu. A rule describes one kind of space user: where it lives, what it is, how safe it is to remove, and the right way to remove it. The app is only as good as its rules.

## Where rules live

- Rules are data, not code. One JSON file, `rules.json`, versioned.
- A copy is bundled inside the app, so Ununu works fully offline.
- Version 1.0.0 uses only the rules built into it: rule updates are not turned on, and Settings > Rules shows no Check now. Rule updates arrive with a later version. What follows describes how they work once a trusted key ships; the code is in place.
- A newer version is fetched from `https://ununu.app/rules/v1/rules.json` only when the user presses Check now; Ununu never checks on its own. The file is signed (Ed25519, verified with CryptoKit). An unsigned or invalid file is ignored and the bundled or last valid version is used.
- Signature: `rules.json.sig` is one line, the base64 of an Ed25519 signature (CryptoKit, `Curve25519.Signing`) over the exact bytes of `rules.json`. Public keys are base64 of the raw 32-byte key. Files are signed with `ununu-rules sign`.
- Trusted keys are compiled into the app (`TrustedKeys.rules` in UnunuRules). A file signed by any of them is accepted, so a key can be rotated by shipping the new key next to the old one. While the list is empty, updates stay off: nothing is fetched and only the bundled file is used.
- Rollback protection: a downloaded file is used only when its version is higher than the rules in use. An equal version is "up to date", a lower one is rejected, even when correctly signed.
- The last accepted file is kept as `rules-cache.json` plus `rules-cache.json.sig`. Its signature is checked again at every launch, so a file changed on disk is never trusted: it is set aside as `rules-cache.rejected-<date>.json` and the bundled file is used. A cached file is also only used while its version is higher than the bundled one, so an app update that bundles newer rules wins.
- Even from Check now, a check runs at most once a day after a successful check, and at most once an hour after a failed one. Only `rules.json` and `rules.json.sig` are requested, over HTTPS, at most 2,000,000 bytes each, with no cookies or cache, and nothing about the user or the Mac is sent.
- New tools get covered by shipping a new rules file, not a new app version.
- The marketing site renders the same file as a public "What Ununu cleans" page (see 07), so the list is always honest and current.

## Rule fields

A rules file has a version, an optional minimum app version, a list of apps that are never leftovers, and the rules:

```json
{
  "version": "0.3.1",
  "minAppVersion": "1.0.0",
  "neverLeftover": ["com.autodesk.fusion360"],
  "rules": [
    {
      "id": "npm-cache",
      "name": "npm cache",
      "category": "developer",
      "explain": "Packages npm downloaded before. npm downloads them again when a project needs them.",
      "after": "The next npm install in any project may take a bit longer.",
      "safety": "safe",
      "stage": 2,
      "source": "https://docs.npmjs.com/cli/commands/npm-cache",
      "needsAdmin": false,
      "minSize": 50000000,
      "inUse": { "processes": ["npm", "node"], "bundleIds": [], "staleDays": 0 },
      "match": { "type": "path", "paths": ["~/.npm/_cacache"] },
      "action": {
        "preferred": { "type": "command", "run": ["npm", "cache", "clean", "--force"] },
        "fallback": { "type": "trash" }
      }
    },
    {
      "id": "node-modules",
      "name": "node_modules",
      "category": "developer",
      "explain": "Packages installed for one project.",
      "after": "Run npm install in the project to get them back.",
      "safety": "rebuildable",
      "stage": 1,
      "source": "https://docs.npmjs.com/cli/configuring-npm/folders",
      "regenerate": "npm install",
      "inUse": { "staleDays": 14 },
      "match": { "type": "dirname", "names": ["node_modules"], "withinMarker": ["package.json"], "roots": "projects" },
      "action": { "preferred": { "type": "delete" } }
    }
  ]
}
```

The JSON Schema is `rules/schema.json` (draft 2020-12). The app's loader (`UnunuRules`) is the enforcement: it checks every rule and reports all problems at once, each naming the rule id. Check a file with `swift run ununu-rules validate <file>` from `app/Packages/UnunuRules`.

Library fields:

- `version`: semver `MAJOR.MINOR.PATCH` of the file.
- `minAppVersion`: optional semver. An app older than this ignores the whole file and keeps the bundled or last valid one.
- `neverLeftover`: bundle ids or folder names never reported as leftovers, for apps that live outside `/Applications`.

Rule fields:

- `id`: lowercase kebab case, unique in the file.
- `name`, `explain`, `after`: non-empty plain text. `explain` says what it is, `after` what happens after removing it.
- `category`: one of `developer`, `creative`, `apps`, `system`, `downloads`, `leftovers`, `browsers`, `ai-tools`.
- `safety`: one of `safe`, `rebuildable`, `review`, `never` (definitions in 04).
- `stage`: clean order 1 to 4 (04): 1 stale project folders, 2 package stores and caches, 3 app caches, 4 everything else.
- `source`: non-empty, a doc link or a reproduction note, so every rule can be checked.
- `regenerate`: how to get it back, such as `npm install`. Required for `rebuildable` rules.
- `needsAdmin`: default `false`. Only allowed on `review` rules.
- `minSize`: bytes, default `0`. Hide matches smaller than this, to keep results meaningful.
- `inUse.processes`: if any of these is running, the item is marked in use. `inUse.bundleIds`: same for apps. An entry ending in `.*` matches every bundle id that starts with the part before it, by whole components: `com.adobe.PremierePro.*` matches `com.adobe.PremierePro.25`, not `com.adobe.PremierePros.25`. `*` is allowed nowhere else. `inUse.staleDays`: only match if nothing inside changed in this many days, `0` (default) means no staleness check.
- `match.type`:
  - `path`: `paths`, fixed paths starting with `~/` or `/`, with `*`, `**` and `?` globs. No `..` component, and nothing as broad as `/`, `~`, `/Users`, `/System`, `/Library`, `/Applications` or `~/Library`. Optional `select`: `all` (default), `newest` or `allButNewest`, applied to each pattern's own matches after expansion. `newest` keeps the match whose last component sorts highest: when both names have a run of digits, the first runs compare as numbers (`v11` after `v10` after `v3`), otherwise by name. `allButNewest` keeps the others. So `pnpm-store` sees only the newest store in pnpm's macOS default folder, and `pnpm-old-stores` the ones older versions left there.
  - `dirname`: `names`, folder names found under the user's project roots (`roots`: `projects`, the only value for now), such as `node_modules`, `.next`, `target`, `DerivedData`. `withinMarker` lists files of which any must sit next to the folder, so `target` only matches next to a `Cargo.toml`, and `node_modules` only next to a `package.json`.
  - `filetype`: `folders` (path rules as above) and `extensions` (lowercase, no dot), such as `dmg` and `pkg` in `~/Downloads`. Optional `olderThanDays` and `minFileSize` (bytes). An empty `extensions` list means any file type.
  - `leftover`: `bundleIdPrefixes`, `folderNames` and `appNames`, at least one non-empty unless `generic` is true: support files whose app is no longer installed (see Leftovers below). An installed app in `appNames` means it is not a leftover. `generic` (default `false`) marks the catch-all rule for any bundle-id-like entry whose vendor has no installed app.
- `action`: `preferred` and `fallback` steps, at least one. `preferred` is the tool's own cleanup when it exists (it knows its own data best); if the tool is not installed or fails, `fallback` is used. Step types:
  - `command`: `run` is the program and its arguments, run directly, never through a shell. The whole command, tool and every argument, must be one of the commands compiled into the app (the table in 04, "Tool commands"); the rules file cannot extend the list, and a file with any other command is rejected whole. The tool is looked up only in the folders that command may be installed in. No element may contain `;`, `|`, `&`, `` ` ``, `$`, `>`, `<` or a newline. An argument may be exactly `{runtimeIdentifier}`, which Ununu replaces with the matched simulator runtime's identifier, an uppercase UUID, before running the command (the step is not used when the item maps to no single runtime, or the identifier is not a UUID); any other `{` or `}` in an argument is invalid. `requiresRunning` lists processes that must be running for the command to work, such as Docker.
  - `trash`: move to the Trash, restorable from Finder.
  - `delete`: remove directly. Only for `rebuildable` rules.
  - `none`: explain only. `never` rules may only have `none` steps.
- Numbers (`stage`, `minSize`, `staleDays`, `olderThanDays`, `minFileSize`) are never negative.

Forward compatibility: a rule with a match or step type this app does not know is skipped, and the rest of the file loads. Unknown extra fields are ignored by the app but logged, and `ununu-rules validate` lists them and fails, so a typo such as `staledays` cannot silently drop a check; the schema rejects them (`additionalProperties: false`). `neverLeftover` entries must be unique, and `extensions` are lowercase letters and digits only, in the schema and the loader alike. A file that is not valid JSON, or has any other problem, is rejected whole.

## Launch coverage

Every rule below comes from real usage. The first three groups are the ones that freed the most space in the original session.

### Developer
- npm cache: `~/.npm/_cacache`; safe; command `npm cache clean --force`, else Trash
- pnpm store: `~/Library/pnpm/store/*`, only the newest; safe; command `pnpm store prune`, else never as files
- Old pnpm stores: `~/Library/pnpm/store/*`, `~/.pnpm-store/*`, `~/.local/share/pnpm/store/*`, all but the newest of each; rebuildable; direct delete; get it back: `pnpm install in projects that still use an older pnpm`
- pnpm stores in other places: `~/.pnpm-store/*`, `~/.local/share/pnpm/store/*`, only the newest of each; review; Trash
- Yarn cache: `~/Library/Caches/Yarn`; safe; command `yarn cache clean`, else Trash
- Yarn Berry cache: `~/.yarn/berry/cache`; safe; Trash (`yarn cache clean` run from the home folder is Yarn 1 and does not clean it)
- Bun cache: `~/.bun/install/cache`; safe; command `bun pm cache rm`, else Trash
- pip cache: `~/Library/Caches/pip`; safe; command `pip3 cache purge`, else Trash
- uv cache: `~/.cache/uv`; safe; Trash
- Cargo download cache: `~/.cargo/registry/cache`; safe; Trash
- Go build cache: `~/Library/Caches/go-build`; safe; Trash
- CocoaPods cache: `~/Library/Caches/CocoaPods`; safe; command `pod cache clean --all`, else Trash
- Gradle caches: `~/.gradle/caches`, in use while `gradle`, `gradlew` or `java` (the Gradle daemon) runs; safe; Trash
- Homebrew cache: `~/Library/Caches/Homebrew`; safe; Trash (no `brew cleanup`: every form of it also removes old installed versions, and can remove unused dependencies)
- Node.js headers for native packages: `~/Library/Caches/node-gyp`; safe; Trash
- Electron downloads: `~/Library/Caches/electron`, `~/Library/Caches/electron-builder`; safe; Trash
- TypeScript cache: `~/Library/Caches/typescript`; safe; Trash
- Playwright browsers: `~/Library/Caches/ms-playwright`; rebuildable; direct delete; get it back: `npx playwright install`
- Puppeteer browsers: `~/.cache/puppeteer`; rebuildable; direct delete; get it back: `npx puppeteer browsers install`
- node_modules in old projects: `node_modules` in project folders next to `package.json`, unchanged for 14 days; rebuildable; direct delete; get it back: `npm install (or pnpm install, yarn)`
- Next.js build output in old projects: `.next` in project folders next to `package.json`, unchanged for 14 days; rebuildable; direct delete; get it back: `npm run build`
- JavaScript build caches in old projects: `.turbo`, `.svelte-kit`, `.nuxt`, `.parcel-cache`, `.angular` in project folders next to `package.json`, unchanged for 14 days; rebuildable; direct delete; get it back: `Build the project again`
- Rust build output in old projects: `target` in project folders next to `Cargo.toml`, unchanged for 14 days; rebuildable; direct delete; get it back: `cargo build`
- Gradle build output in old projects: `build`, `.gradle` in project folders next to `build.gradle` or `build.gradle.kts` or `settings.gradle` or `settings.gradle.kts`, unchanged for 14 days; rebuildable; direct delete; get it back: `./gradlew build`
- Python environments in old projects: `.venv`, `venv` in project folders next to `pyproject.toml` or `requirements.txt` or `setup.py` or `Pipfile`, unchanged for 30 days; review; Trash
- Xcode DerivedData: `~/Library/Developer/Xcode/DerivedData/*`; rebuildable; direct delete; get it back: `Build the project in Xcode again`
- Xcode archives: `~/Library/Developer/Xcode/Archives/*`; review; Trash
- Xcode device support: `~/Library/Developer/Xcode/iOS DeviceSupport/*`, `~/Library/Developer/Xcode/watchOS DeviceSupport/*`, `~/Library/Developer/Xcode/tvOS DeviceSupport/*`, `~/Library/Developer/Xcode/visionOS DeviceSupport/*`; safe; Trash
- Simulator caches: `~/Library/Developer/CoreSimulator/Caches`; safe; Trash
- Swift Package Manager cache: `~/Library/Caches/org.swift.swiftpm`; safe; Trash
- Older simulator runtimes: `/System/Library/AssetsV2/com_apple_MobileAsset_*SimulatorRuntime/*.asset`; review; command `xcrun simctl runtime delete {runtimeIdentifier}`, else never as files
- VS Code caches: `~/Library/Application Support/Code/Cache`, `~/Library/Application Support/Code/CachedData`, `~/Library/Application Support/Code/CachedExtensionVSIXs`; safe; Trash
- Cursor caches: `~/Library/Application Support/Cursor/Cache`, `~/Library/Application Support/Cursor/CachedData`, `~/Library/Application Support/Cursor/CachedExtensionVSIXs`; safe; Trash
- JetBrains IDE caches: `caches`, `index`, `compile-server` and `jcef_cache` in `~/Library/Caches/JetBrains/*` (each IDE version), in use while any `com.jetbrains.*` app runs; safe; Trash. Local History (`LocalHistory`), which can hold edits not yet committed, is never matched; a test proves it.
- JetBrains IDE project data: `vcs-log`, `external_build_system` and `projects` in `~/Library/Caches/JetBrains/*`; review; Trash
- Docker data: `~/Library/Containers/com.docker.docker/Data/vms`; review; command `docker builder prune --force` (only while com.docker.backend runs: removes dangling build cache only; images, containers, volumes and their data stay), else never as files
- Rust toolchains: `~/.rustup/toolchains/*`; review; Trash
- Android system images: `~/Library/Android/sdk/system-images/*/*`; review; Trash
- Android emulators: `~/.android/avd/*.avd`; review; Trash

### AI tools
- Ollama models: `~/.ollama/models`; review; Trash
- LM Studio models: `~/.lmstudio/models`, `~/.cache/lm-studio/models`; review; Trash
- Hugging Face cache: `~/.cache/huggingface/hub`; review; Trash
- Claude VM bundles: `~/Library/Application Support/Claude/vm_bundles`; review; Trash

### Creative
- Adobe media cache: `~/Library/Application Support/Adobe/Common/Media Cache Files`, `~/Library/Application Support/Adobe/Common/Media Cache`, `~/Library/Application Support/Adobe/Common/Peak Files`; safe; Trash
- Adobe Camera Raw cache: `~/Library/Caches/Adobe Camera Raw*`; safe; Trash
- DaVinci Resolve cache: `~/Movies/CacheClip`, `~/Library/Caches/com.blackmagic-design.DaVinciResolve`; safe; Trash
- Figma cache: `~/Library/Caches/com.figma.Desktop`, `~/Library/Application Support/Figma/DesktopProfile/*/Cache`, `~/Library/Application Support/Figma/DesktopProfile/*/Code Cache`, `~/Library/Application Support/Figma/DesktopProfile/*/GPUCache`; safe; Trash
- Redshift cache: `~/Library/Caches/Redshift`; safe; Trash

### Browsers
- Chrome cache: `~/Library/Caches/Google/Chrome`; safe; Trash
- Chrome code and graphics caches: `~/Library/Application Support/Google/Chrome/*/Code Cache`, `~/Library/Application Support/Google/Chrome/*/GPUCache`, `~/Library/Application Support/Google/Chrome/*/Service Worker/CacheStorage`; safe; Trash
- Arc cache: `~/Library/Caches/Arc`, `~/Library/Caches/company.thebrowser.Browser`; safe; Trash
- Brave cache: `~/Library/Caches/BraveSoftware`; safe; Trash
- Edge cache: `~/Library/Caches/Microsoft Edge`; safe; Trash
- Firefox cache: `~/Library/Caches/Firefox/Profiles/*/cache2`; safe; Trash
- Safari cache: `~/Library/Caches/com.apple.Safari`; safe; Trash

### Apps
- App updater caches: `~/Library/Caches/*-updater`, in use while an app's updater (`ShipIt`) runs or when changed in the last 3 days; safe; Trash
- Slack cache: `~/Library/Application Support/Slack/Cache`, `~/Library/Application Support/Slack/Code Cache`, `~/Library/Application Support/Slack/Service Worker/CacheStorage`, `~/Library/Containers/com.tinyspeck.slackmacgap/Data/Library/Application Support/Slack/Cache`; safe; Trash
- Discord cache: `~/Library/Application Support/discord/Cache`, `~/Library/Application Support/discord/Code Cache`; safe; Trash
- Spotify cache: `~/Library/Caches/com.spotify.client`; safe; Trash
- Microsoft Teams cache: `~/Library/Containers/com.microsoft.teams2/Data/Library/Caches`; safe; Trash
- iPhone and iPad backups: `~/Library/Application Support/MobileSync/Backup/*`; never; shown only, never removed

### System
- Your app logs: `~/Library/Logs/*`, crash reports included; review; Trash
- Leftover macOS install files: `/macOS Install Data`; never; shown only, with the Terminal command to remove it yourself
- iPhone and iPad software updates: `~/Library/iTunes/iPhone Software Updates/*.ipsw`, `~/Library/iTunes/iPad Software Updates/*.ipsw`; review; Trash

### Downloads
- Old installers in Downloads: files with `.dmg`, `.pkg`, `.mpkg` in `~/Downloads` older than 30 days; review; Trash
- Old archives in Downloads: files with `.zip`, `.rar`, `.7z`, `.tar`, `.gz`, `.tgz`, `.xz`, `.bz2` in `~/Downloads` older than 60 days; review; Trash
- Large old downloads: any file in `~/Downloads` older than 90 days, each over 500 MB; review; Trash

### Leftover rules
- Maxon and Redshift leftovers: ids starting with `com.maxon`, `net.maxon`, `com.redshift3d` or folders named `Maxon`, `Redshift`, unless one of Cinema 4D, Maxon App, Redshift, ZBrush, Red Giant is installed; review; Trash
- Adobe leftovers: ids starting with `com.adobe` or folders named `Adobe`, unless one of Adobe Creative Cloud, Adobe Photoshop, Adobe Illustrator, Adobe Premiere Pro, Adobe After Effects, Adobe InDesign, Adobe Lightroom Classic, Adobe Acrobat, Adobe Acrobat Reader is installed; review; Trash
- Leftovers of removed apps: support files of any app that is no longer installed; review; Trash

### Not added, by decision
- Mail downloads: Mail data is protected by the guard.
- Emptying the Trash: an app feature, not a rule ("Empty these from the Trash afterwards" on Review empties only what the clean moved there).
- Blender and Lightroom previews: no safe cache location to target.

## Leftovers of uninstalled apps

1. Build the set of installed apps once per run: every `.app` up to 3 levels deep in `/Applications`, `~/Applications` and `/System/Applications` (never inside an app, never through a symlink). From each app's Info.plist: its bundle id, its names (`CFBundleName`, `CFBundleDisplayName`, `CFBundleExecutable` and the folder name), and its vendor key, the first two components of the bundle id (`com.maxon`). An iPhone or iPad app installed on the Mac is a wrapper: its bundle id is read from `Wrapper/<Name>.app/Info.plist` inside it (the `WrappedBundle` symlink is never followed). Launch Services is also asked whether an app with an entry's exact bundle id exists anywhere.
2. Look only at the direct children of `~/Library/Application Support`, `~/Library/Preferences`, `~/Library/Caches`, `~/Library/Containers`, `~/Library/Group Containers`, `~/Library/Saved Application State`, `~/Library/Logs`, `~/Library/HTTPStorages`, `~/Library/WebKit`, and of `/Library/Application Support`, `/Library/Preferences`, `/Library/Caches` and `/Library/Logs`. Symlinks are never leftovers. Items in `/Library` usually need an administrator to remove.
3. Each entry gets an id from its name: a trailing `.plist`, `.savedState` or `.binarycookies` is removed, and in Group Containers a leading team id (10 uppercase letters or digits and a dot) and then `group.` are removed. `ABCDE12345.group.com.vendor.shared` becomes `com.vendor.shared`. An id looks like a bundle id when it has at least 3 dot-separated parts of letters, digits, `-` or `_`.
4. Vendor rules (`leftover` rules with `bundleIdPrefixes`, `folderNames`, `appNames`): an entry matches when its id starts with one of the prefixes by whole parts (`com.maxon` matches `com.maxon.cinema4d`, not `com.maxonite`), or its name equals one of the folder names, ignoring case. It is not a leftover while the vendor is still installed: any installed app whose bundle id starts with one of the prefixes, any installed app named in `appNames`, or Launch Services knowing the entry's id.
5. The generic rule (`generic: true`) covers everything else: an entry whose id looks like a bundle id, does not start with `com.apple.`, and that no vendor rule matched. It is a leftover only when no installed app shares its vendor key and Launch Services does not know its id. Checking the vendor, not the exact app, keeps helpers like `com.figma.agent` safe while Figma is installed.
6. `neverLeftover` removes an entry from every leftover rule when its name equals an entry of the list (ignoring case) or its id starts with one by whole parts. Some apps install themselves outside /Applications (Fusion lives in Application Support), so the rule library lists them here.
7. Leftovers are always `review`, never preselected. Name matching can be wrong. A sandboxed app's container (`~/Library/Containers`, `~/Library/Group Containers`) may hold documents the app saved, and the leftover rules' texts say so. Only directory listings and installed apps' Info.plist files are read, never the contents of a leftover.

## Unknown big items

Planned, not in version 1.0.0: an "Unrecognized" group listing anything over 1 GB that no rule matches, with its path and size, never preselected. Until then, big folders no rule matches show in the Space map, and big files in Large files.

## Contributing rules

Rules are written so outsiders can add them through pull requests to the rules file: one JSON object, one explanation, one safety level. A rule needs a source or a reproduction note before it is merged.
