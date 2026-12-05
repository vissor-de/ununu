# Changelog

All notable changes to Ununu are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and Ununu uses [semantic versioning](https://semver.org/spec/v2.0.0.html). The rule library has its own version in `rules/rules.json`.

## [1.0.1] - 2026-12-05

### Fixed

- Buttons never wrap. Every button label stays on one line. When the window is narrow, Cleanable's bottom bar drops the "Review first items are ticked one by one" hint first, then moves Select all and Deselect all into a menu on the selected count. The count, the total and Review and clean always show in full, down to the smallest window (1100 × 700).
- Select all and Deselect all in Review. The Review first group has both buttons in its header, in place of "tick each one". The total, the Free after bar and the Clean button update at once. VoiceOver says "Select all review first items" and "Deselect all review first items".
- Ticks carry over from Cleanable to Review. Whatever is ticked in Cleanable arrives ticked in Review, including single folders or files ticked in the detail panel, and nothing else is ticked. Review first items stay unticked in Cleanable until you tick them. "Clean only this" opens Review with exactly that item's ticked parts, or the whole item when none of its parts is ticked; its Review first parts arrive ticked only if you ticked them.
- Going back on the Space map works every way, from any depth: the path buttons, Escape, the mouse back button, the trackpad swipe, and Space map in the sidebar, which goes back to the top. One click on the folder you just left no longer opens it again, and the path line always fits, with "Macintosh HD" always shown. A new scan keeps you on the same level, or moves you to the nearest parent when that folder is gone.

## [1.0.0] - 2026-12-05

The first version.

### Added

- A scan of the whole disk, with an Overview of used, cleanable and free space by category.
- Cleanable: every item Ununu can remove, with a plain explanation, what happens after, and one of four tags (Safe, Rebuildable, Review, Never).
- In-use protection: nothing is offered while its app or tool is running or while it changed recently, and the check runs again right before each item.
- "Leave projects alone if changed in the last" in Settings, General: 3, 7, 14, 30 or 60 days, 14 by default. A change applies to Cleanable at once, without a new scan.
- Recently changed, kept for now: projects held back only by their age are listed in their own group at the bottom of Cleanable. "Clean anyway" moves one into its category, not ticked, until the next scan, and "Keep for now" moves it back. It is never offered for a project in use, and the checks before cleaning still stop it if it comes into use.
- In use and Kept: a Cleanable row with nothing to clean shows its real size on disk and says why, In use when it is open or running right now, Kept when a rule keeps it on purpose (such as the newest simulator runtime). Totals, the bottom bar and the Overview dial count only what can be cleaned, and the Overview dial follows the age setting and "Clean anyway" at once. The Space map's cleanable figures follow them too.
- One selection border for the selected Space map tile and the selected rows in Cleanable and Large files: 1.5 pt inside the shape in the text colour at 50%, 2 pt at 100% with Increase Contrast.
- Review before every clean: what goes to the Trash, what is removed directly, and which tool commands run.
- Step-by-step cleaning. Stop after this step lets the step that is running finish, then nothing after it starts; a running command is never cut off.
- Measured results: free space is read before and after each clean. Free space is shown as Finder shows it, estimates say "up to", and sizes never round up.
- History of every clean, with Put back for items still in the Trash.
- A space map of the whole disk.
- Large files: your own files over a size you pick (500 MB by default), or not opened in a year, to move to the Trash one by one.
- 70 built-in rules (rules 0.3.1): 38 safe, 9 rebuildable, 21 review and 2 never.
- Simulator runtimes: the newest runtime of each platform and of each device that needs a runtime of its own (such as the iPhone Duo) is kept, versions compare as numbers and the higher build wins a tie. When simctl cannot say which runtime a simulator needs, every runtime is kept. Rules 0.3.1 says so in the rule's explanation.
- Reopening after Full Disk Access quits Ununu only once the new instance is running; when it cannot start, Ununu stays open and says so, with a Quit button.
- Keyboard and VoiceOver support on every screen, Reduce Motion and Increase Contrast.
- Runs on macOS 14 or later. Free software under GPL-3.0-or-later.
- No network calls. Rule updates and app updates arrive with a later version.

[1.0.1]: https://github.com/vissor-de/ununu/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/vissor-de/ununu/releases/tag/v1.0.0
