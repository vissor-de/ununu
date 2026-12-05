# 04 Safety model

A cleaner earns trust slowly and loses it in one bad delete. These rules are not negotiable.

## Safety levels

| Level | Meaning | Preselected | Default action |
|---|---|---|---|
| safe | Cache or temporary data. The owning app recreates it on its own. | Yes | Tool command, else Trash |
| rebuildable | Removing it is harmless, but the user runs one command to get it back (npm install). | Yes, if stale | Delete |
| review | Probably not needed, but only the user can know (installers, backups, leftovers, Docker). | No | Trash |
| never | Ununu sees it, explains it, and never removes it. | Never selectable | None |

## Never touched

- Contents of Documents, Desktop, Pictures and Movies, except matches of specific rules (such as stale node_modules inside a project on the Desktop). Ununu never selects personal files.
- Photos, Music and TV libraries, Mail and Messages data, Keychains, iCloud Drive files.
- `.ssh`, `.gnupg`, credential stores, password manager data, and Contacts, Calendars, Notes and Reminders data.
- Git repositories' tracked content and `.git` folders.
- Anything inside `/System` and the sealed system volume.
- Any path that Ununu could not fully read during the scan.

These are enforced in code as a hard deny list checked right before every file removal (Trash and direct delete), not only in the rules file, so a bad rule update can never delete them. Command steps do not go through the path deny list, because a command names no path. They are limited instead to the exact commands compiled into the app (see Tool commands), each of which only removes a tool's own rebuildable data.

Large files (a file the user picks to move to the Trash) gets the same deny list, and is also refused when git tracks it (or when it sits in a repository git cannot check), and when any process has it open (or, for a virtual machine bundle, any file inside it), so a running virtual machine's disk is never moved under it.

The compiled list (`SafetyGuard` in UnunuSafety), checked in this order right before every removal; the first failure wins:

- Level and method: `never` items are never removed; direct delete is only for `rebuildable` items.
- Form: the path must still exist, must not be a symlink and must not be reached through one, and must not be an `.app`. A path that differs from the disk only in upper and lower case (APFS ignores case) is checked under its on-disk spelling, not refused as a symlink.
- Readability: anything not fully read during the scan is refused.
- Too broad: `/`, the home folder, `~/Library`, `~/Library/Application Support`, `~/Library/Caches`, `~/Library/Preferences`, `~/Library/Containers`, `~/Library/Group Containers`, `~/Desktop`, `~/Documents`, `~/Downloads`, `~/Pictures`, `~/Movies`, `~/Music`, `/Library`, `/Library/Application Support`, `/Library/Caches`, `/Applications`, `/Users`, `/Users/Shared`.
- Allowed roots: only items inside the home folder, `/Library` or `/Users/Shared`. Everything in `/System`, `/usr`, `/bin`, `/sbin`, `/private`, `/opt` and `/Applications` is refused as files; tools like brew and xcrun clean their own data through their commands.
- Protected locations, and everything inside them: `~/Library/Keychains`, `/Library/Keychains`, `~/Library/Mail`, `~/Library/Messages`, `~/Library/Containers/com.apple.mail`, `~/Library/Mobile Documents` (iCloud Drive), `~/Library/CloudStorage`, `~/Library/Application Support/MobileSync/Backup` (device backups), `~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.kube`, `~/.config/gcloud`, `~/.docker/config.json`, `~/.netrc`, `~/.npmrc`, `~/Library/Application Support/1Password`, `~/Library/Group Containers/2BUA8C4S2C.com.1password`, `~/Library/Application Support/Bitwarden`, `~/Library/Safari`, `~/Library/Cookies`, `~/.git-credentials`, `~/.config/gh`, `~/.config/op`, `~/.cargo/credentials`, `~/.cargo/credentials.toml`, `~/.pypirc`, `~/.gem/credentials`, `~/.password-store`, `~/Library/Application Support/KeePassXC`, `~/Library/Containers/com.bitwarden.desktop`, `~/Library/Containers/com.agilebits.onepassword7`, `~/Library/Group Containers/2BUA8C4S2C.com.agilebits`, `~/Library/Application Support/AddressBook`, `~/Library/Calendars`, `~/Library/Group Containers/group.com.apple.notes`, `~/Library/Group Containers/group.com.apple.reminders`, `~/Library/Reminders`.
- Media libraries: any path with a part ending in `.photoslibrary`, `.musiclibrary`, `.tvlibrary`, `.aplibrary` or `.fcpbundle`, with no exception.
- Personal folders (`~/Desktop`, `~/Documents`, `~/Pictures`, `~/Movies`, `~/Music`): refused, with two exceptions. A `dirname` match whose folder name is one of the rule's names and whose marker file is still next to it (checked again on disk), and a `path` rule that names a fixed folder right below the personal folder, such as `~/Movies/CacheClip`. Filetype and leftover rules get no exception. Downloads is not a personal folder.
- Git: anything inside a `.git` folder is refused. Inside a repository (the nearest folder with `.git` up to 12 levels above), `git ls-files` must list nothing at or below the item; when git cannot answer (missing, timeout after 10 seconds, error), the item is refused. Ununu uses the git of the active developer folder (`/var/db/xcode_select_link`, then the Command Line Tools and Xcode), never the `/usr/bin/git` shim, so a Mac without developer tools never sees an install dialog: items inside repositories are then refused. The repository is untrusted, so git runs with a fixed environment (no system or global config, no terminal prompts, no optional locks) and with `core.fsmonitor=false`, `core.hooksPath=/dev/null`, `core.untrackedCache=false` and `protocol.allow=never`, so nothing in the repository's config can start a program.

## In use

An item is in use when any of these is true:

- A process or app from the rule's `inUse` list is running. The process list comes from `sysctl` (`KERN_PROC`) and `proc_pidpath`, for apps and command-line tools like node and npm alike, read fresh for each check.
- Something inside changed within the rule's `staleDays`. For project rules (`dirname`), the Settings choice "Leave projects alone if changed in the last" (3, 7, 14, 30 or 60 days, default 14) replaces the rule's value when the rule uses the project default of 14 days; a rule with a longer value of its own (Python environments, 30 days) keeps it unless the setting is longer still. A stored value from an earlier version moves to the nearest choice (the longer one on a tie). Changing the setting applies at once to the last scan's matches, without a new scan.
- For project folders: the project folder itself changed within `staleDays` (catches a project Claude Code is working on right now even if node_modules was not touched).

In-use items are shown, greyed out, with the reason ("Chrome is open"). They cannot be selected until the reason is gone. The user can quit an app from that row.

Recently changed, kept for now: an item held back only because it changed within the age limit is not greyed out in its category. It is listed in its own group at the bottom of Cleanable with "Clean anyway".

- "Clean anyway" moves the item into its category with its normal tag, not ticked, with the line "Changed 3 days ago, included by you" here and in Review. "Keep for now" moves it back.
- The choice is never saved. Every new scan keeps every recent project again.
- It is never offered when anything else holds the item: an app or process from the rule, or a process working in the project. Those items keep the in-use treatment.
- An included item goes into the plan with an age limit of 0, so the checks before cleaning skip only the age. The planner, the final check right before removal and the check before a command still look for running apps and processes working in the project on a fresh process list, and stop the item if one appears after "Clean anyway".

- Process checks for project folders are per project: any process whose working folder is the project or inside it blocks it, whatever the process is (not only those in the rule's `inUse` list). A dev server in one project never blocks cleaning another.
- Simulator runtimes are kept (the Kept tag) by these rules, read from `xcrun simctl runtime list -j`, `xcrun simctl list devices -j` and `xcrun simctl list devicetypes -j` (never run as root; the only runtime command is still `xcrun simctl runtime delete {runtimeIdentifier}`, with an uppercase UUID):
  - Runtimes are grouped by platform plus the device suffix of their runtime identifier: the part after the version, so `com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4` is in the group "iOS, iPhone19-4" and `com.apple.CoreSimulator.SimRuntime.iOS-27-2` in the group "iOS" (no suffix is a group of its own). A device-specific runtime is never compared with the general one, so a newer general runtime never makes it look old.
  - The newest runtime of each group is kept. Versions compare as numbers, part by part (27.10 is newer than 27.9). At the same version the higher build wins (builds compare by their runs of digits as numbers and their letters, so 24B9020s is higher than 24B5010); at the same build the lower identifier, so the order of simctl's list never matters.
  - Every other runtime has a newer one in its own group, so the simulator devices that depend on it keep a runtime to run on. A runtime that any device depends on is never offered unless such a newer runtime exists.
  - Any runtime with a booted simulator is kept ("Used by a running simulator").
  - When the devices cannot be read (simctl list devices fails or its output is not understood), or a runtime has no runtime identifier to match devices by, which runtime a device needs is unknown: the runtime is kept with "Could not be matched to a simulator runtime". A runtime-like item that cannot be matched to a runtime Xcode reports gets the same reason and is never offered.
  - Reasons: "Newest iOS runtime (27.2)" for a general runtime; "Newest iOS runtime for iPhone Duo (27.2)" for a device-specific one, with the device type's display name from `simctl list devicetypes` (its model identifier "iPhone19,4" matches the suffix "iPhone19-4"; the suffix itself stands in when simctl does not name it); and when two kept runtimes would read the same, the build is added: "Newest iOS runtime (27.2, 24B5010)".
  - The check runs again right before the delete command, on a fresh simctl list, with the same rules.
- A final check runs immediately before each removal, never from a cached decision: the hard deny list again, then the in-use checks on a fresh process list and fresh modification dates of the item, its project and the project's top-level entries.

## Removal methods

- Tool command first. If a tool has its own cleanup command that only removes rebuildable data (`npm cache clean --force`, `pnpm store prune`, `xcrun simctl runtime delete <runtime>`, `docker builder prune --force`), Ununu runs it. The tool knows its own data structure. Commands that can remove installed software or user data (`brew cleanup`, which also removes old installed versions and unused dependencies; `docker system prune`, which removes stopped containers and what was saved in them) are not used.
- Trash second. `FileManager.trashItem`, which keeps the item restorable from Finder. Right before the move, no folder on the way may be a symlink (the parent is opened with `O_NOFOLLOW_ANY`).
- Direct delete only for `rebuildable` items, for data with very many small files that a tool rebuilds. The rules that use it: stale node_modules, stale .next builds, stale JavaScript build caches, stale Rust `target` folders, stale Gradle builds, Xcode DerivedData, Playwright and Puppeteer browsers, and old pnpm stores. Moving millions of files to Trash makes emptying Trash painfully slow, which was learned in the manual session. The confirmation screen says clearly that these are removed directly and how to get them back.
- How a direct delete runs: the parent folder is opened with `O_NOFOLLOW_ANY`, so no folder on the way may be a symlink; the item is checked through that open folder, renamed inside it to a hidden `.ununu-deleting-` name (atomic), checked again, and removed with `removefileat` relative to the same open folder, which never follows a symlink. Swapping a folder on the way for a symlink after the final check therefore cannot redirect the delete. If removal stops part way, what is left stays visible under that name and is reported.
- A Trash move that fails is reported as failed. It is never turned into a delete.
- Stop after this step: the step that is running goes on to its end, every one of its items, or its command until it exits by itself, and then no later step starts. Stop never terminates a command. The history records the steps that never started as cancelled. (Only when nothing listens to the run any more, for example after a crash of the window, is the run cancelled hard: it stops between items and before each command, an item that started still finishes, and a running command is terminated. Force quitting the app is outside Ununu's control.)

## Tool commands

- A rule can only run a command that is in the list compiled into the app (`AllowedCommands` in UnunuRules): the tool and its exact arguments. The only placeholder is `{runtimeIdentifier}`, a simulator runtime's identifier, accepted only as an uppercase UUID (8-4-4-4-12 hexadecimal digits).
- A rules file with any other command is rejected as a whole when it loads, and the command is logged. The planner checks again and never plans an unknown command; the runner checks again before it starts one.
- Right before a command runs, the guard checks it once more (`SafetyGuard.checkCommand`): the command is on the list, the tool resolved to an absolute path whose name is the tool, inside a folder that command may be installed in (such as `/opt/homebrew/bin` or `/usr/local/bin`; `/usr/bin` only for xcrun; the user's own Node, Bun, pnpm or Docker folder), and the file is a regular executable that nobody but its owner can write. Anything else is skipped with its reason and never runs.
- Commands never run through a shell, and get a fixed environment, so nothing can be injected through it: HOME, `LANG=en_US.UTF-8`, and a PATH made of a fixed folder list (`/opt/homebrew/bin`, `/usr/local/bin`, `~/.bun/bin`, `~/.cargo/bin`, `~/.volta/bin`, `~/.local/bin`, `~/Library/pnpm`, `~/.npm-global/bin`, `~/.docker/bin`, the newest `~/.nvm/versions/node/*/bin`, then `/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`), never the user's shell PATH. stdin is /dev/null and the working folder is the home folder.

| Tool | Arguments |
|---|---|
| npm | `cache clean --force` |
| pnpm | `store prune` |
| yarn | `cache clean` |
| bun | `pm cache rm` |
| pip3 | `cache purge` |
| pod | `cache clean --all` |
| xcrun | `simctl runtime delete {runtimeIdentifier}` |
| docker | `builder prune --force` |

## Clean order

Order matters for the real gain. Ununu runs actions in this order:

1. Stale project folders (node_modules, .next, target)
2. Package manager stores and caches (pnpm store prune after step 1 frees far more)
3. App caches
4. Everything else

## Clean plan and dry run

- Before anything runs, the selection becomes a plan: steps in clean order, and inside a stage, file steps (Trash and direct delete) before tool commands.
- One command step per rule: a command like `npm cache clean --force` runs once for all of that rule's items. A command naming a simulator runtime runs once per runtime.
- Admin items are shown with their exact Terminal command (`sudo mv '<path>' "$HOME/.Trash/"`) and are never run by the app in version 1.0.0 (see Admin-level items).
- One result per path, first rule wins: when two rules find the exact same path, only the rule that comes first in the library shows it (the overlap is still recorded). So an old zip in Downloads is listed under Old archives, not also under Large old downloads.
- The dry run calls the final check on every planned item exactly as a clean would, and changes nothing: no command runs, no file is touched.

## Confirmation

- One review screen before every clean: total size, item list grouped by category, which items go to Trash and which are removed directly.
- No clean starts without an explicit button press. No scheduled automatic cleaning in v1.
- Cleanable never offers Select all for Review first items. In Review, Select all and Deselect all only act on Review first items that are already in the plan; they never add an item to the plan.

## History and undo

- Every clean writes a history entry: date, items, sizes, method per item, measured gain.
- Trashed items can be restored from the history screen as long as they are still in Trash.
- Directly deleted items show their regenerate hint in history ("run pnpm install in ~/Developer/weather-kit").
- The history file is `history.json` in `~/Library/Application Support/Ununu/` (folder mode 0700, file mode 0600, written atomically): `{ "schemaVersion": 1, "entries": [...] }`, ISO 8601 dates, newest entry first, at most 200 entries: when a new one would make 201, the oldest is dropped first, so History always holds the last 200 cleans (and Large files moves to the Trash). Settings > General "Clear history" deletes history.json and any history-unreadable files after a confirmation; items already in the Trash stay there, but can no longer be put back from Ununu. Each entry stores, besides the strictly free space before and after (`capacityBefore`, `capacityAfter`, the measured gain), the free space Finder showed before and after (`finderFreeBefore`, `finderFreeAfter`, for display only), and each item its kind (folder or file); entries written before these existed decode without them. A corrupt file or one with another schema version is renamed to `history-unreadable-<yyyy-MM-dd-HHmm>.json` in the same folder and kept, never deleted; a new history starts, and History says so until the next clean. Paths and sizes in it never leave the Mac.
- Every item of a clean is recorded, including skipped, failed and cancelled ones, with its method, outcome, Trash path or command.
- "Empty these from the Trash afterwards" (Review, off by default): after the run, before free space is read again, each item of this clean whose outcome is "moved to the Trash" is deleted from the Trash for good, through the same delete as everything else (no symlink followed, renamed before removal). Only paths the run itself reported, and only when the item sits directly in the user's Trash (`~/.Trash`, the folder resolved, the path free of `.` and `..`); anything else is refused, logged and left alone. Nothing else in the Trash is ever touched. The history item records `emptiedFromTrash`; such items cannot be put back. When emptying one fails, it stays in the Trash as a trashed item, its error goes into the history, and the others go on.
- Put back only works for items that went to the Trash and are still there (never for items emptied from it, nor for one whose emptying stopped part way). It never overwrites anything: if something now exists at the original path, or the original folder is gone, the item stays in the Trash and the history says why. The move refuses a symlink anywhere on either path. If the history cannot be saved after the move, the item is moved back into the Trash, so History never offers Put back for an item that is no longer there.
- Every change to the history (a clean's entry, a Large files move, Put back, Clear history) holds an exclusive lock on `.history.lock` in the history folder for the whole read, change and write, so two writers never lose each other's entries. Clear history leaves the lock file.

## Admin-level items

Some space sits in places owned by root (`/Library`, `macOS Install Data`, other users' files, items installed by system installers, like the Redshift folder in the manual session).

Admin cleaning from inside the app is planned, fully transparent. Before any admin action the user will see, in plain words:
- exactly which items will be removed, with full paths and sizes,
- why macOS needs the password for them (they belong to the system, not to the user),
- the exact command Ununu will run, shown in full.

Only then macOS asks for the password. Nothing admin-level ever happens in the background or bundled silently with normal items. Admin items are always `review` level and listed in their own group on the review screen.

In version 1.0.0 these items are shown with an explanation and the exact command the user can run in Terminal; the app does not remove them. Removing root-owned files needs a privileged helper (SMAppService), which adds a security surface and review effort, so it is planned for a later version once the core is trusted.

## Honesty rules for the UI

- Never use fear words ("your Mac is at risk", "critical junk").
- Never round sizes up. Every size goes through ByteSize, which truncates to the shown precision (42.66 GB is "42.6 GB"), in decimal units like Finder. Estimates, what a clean will probably free, say "up to"; measured numbers never do.
- Free space is always the figure Finder shows (`volumeAvailableCapacityForImportantUsageKey`). The measured gain after a clean uses the strictly free space (`volumeAvailableCapacityKey`), so purgeable space cannot inflate it.
- Never claim speed improvements.
- Always show the measured gain after a clean, even when it is smaller than the estimate, with the reason.
