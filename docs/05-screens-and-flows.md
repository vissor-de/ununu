# 05 Screens and flows

This document lists every screen, what it shows, and how the user moves between them. The visual design (layout, type, colour, motion) is in design/README.md. Icons: Tabler.

## Window structure

Single main window with a sidebar that stays put while the content area scrolls.

Sidebar items:
1. Overview
2. Cleanable
3. Space map
4. Large files
5. History

Settings is not in the sidebar: it opens in its own window from the app menu (Ununu > Settings, Command-comma).

The logo row shows the Ununu symbol and, right-aligned, the version from the app bundle ("v" plus CFBundleShortVersionString, such as "v1.0.0") in 12 pt text2. The number is never written into the code.

A small free-space indicator sits at the bottom of the sidebar at all times: free GB and a thin bar.

Sizes never round up anywhere: ByteSize truncates to the shown precision (whole KB and MB, one decimal for GB and TB), so 999.96 GB shows as 999.9 GB and 1,000 GB and up shows in TB. Estimates of what a clean will free say "up to" (the Overview dial and Review's big number with an "up to" line above them, "Clean up to <size>", the Cleanable header and selected total, the Cleanable legend, the Space map's "Up to <size> can be cleaned" and Review's Trash line). Measurements (Done, History, free space) never do.

Free space, everywhere it is shown (the sidebar, the Overview dial's free ticks and its Free legend, the Space map's Free tile, Review's "Free now" and "Free after", Done's "Free before" and "Free now", History's free space line, and the almost-full notice), is the figure Finder shows: volumeAvailableCapacityForImportantUsageKey of the startup volume's data volume (/System/Volumes/Data), rounded down with ByteSize so it never overstates. One FreeSpaceMonitor is the only source: it reads every 5 seconds while Ununu is the active app and once as soon as it becomes active, never in the background, and once more right after a clean, a Put back, a Large files Move to Trash and a scan. The rest of the scan stays as scanned; the Space map's Free tile resizes on the next layout. Measured gains (a clean, a Large files Move to Trash, History's "freed") keep using strictly free space (volumeAvailableCapacityKey), so purgeable space never inflates them.

## Flow 1: First launch

1. Welcome: the headline "See where your space went.", the line "Ununu scans your Mac, explains every item in plain words and only removes what is safe to remove.", three points ("Every item explained before anything is removed", "Your files and anything in use stay untouched", "Nothing about your files leaves your Mac"), "Free and open source, by Vissor" and the button Continue.
2. Full Disk Access: explains in plain words why it is needed (without it, macOS hides folders and the numbers are wrong). Button opens the exact System Settings pane (`x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles`). The screen detects the grant live and moves on by itself ("Waiting for access. Ununu continues by itself."); when macOS needs it, "macOS may need Ununu to reopen to see the change" and "Reopen Ununu". Reopen Ununu starts a new instance of the app through Launch Services and quits this one only once the new one has finished launching (a separate process, within 10 seconds). When it does not start, Ununu stays open and the line becomes "Ununu could not reopen itself. Quit it and open it again from Applications." with a "Quit" button. Secondary option: "Scan without it": the scan runs, and the No Full Disk Access notice says sizes may be lower than they really are.
3. First scan starts immediately and lands on Overview.

## Overview

The answer to "where did my space go".

- Header: "Overview", a status line and Rescan (disabled while a scan runs). The status reads "Scanning, 1.2 million files" while the disk is walked, "Finding cleanable items, 41 of 67 rules" while rules are matched, then "Scanned 5 minutes ago", or "Scan failed".
- Left: the cleanable space by rule category (Developer, Downloads, Apps, AI tools, Leftovers, Creative, Browsers, System; at most six rows, largest first, the largest filled ink). A row opens Cleanable at that category. While scanning, quiet placeholder rows pulse.
- "Ready to free" and the category sizes come from the same items as Cleanable, with the age setting and "Clean anyway" applied, so the number always equals Cleanable's header total and changes at once when either changes, without a scan.
- Right, the dial card: 81 ticks for used, cleanable and free space; in the centre the number "up to 42.6 GB" over "Ready to free" when done, the bytes scanned so far ("Scanned of 410.8 GB used") while scanning, and "Found so far" while finding. Under the dial the legend (Used, Cleanable up to <size>, Free) and the button "Review and clean", which opens Cleanable. Free is the Finder figure.
- Nothing to clean: "Your Mac is tidy" in the dial (see Edge states). Purgeable space and snapshots are not explained on Overview in 1.0.0; that is planned.

## Cleanable

The main working screen. It shows the last scan and never starts one on its own; while a scan runs it shows the Overview placeholder rows and fills in when the scan is done.

- One row per rule, gathering every match that rule found (for example "Stale node_modules", 18 folders). Counted rows, here, in Review and in History, say "<n> folders" when every item is a folder, "<n> files" when every item is a file and "<n> items" when mixed. Rules marked never are not listed.
- Header: "Cleanable", then "<n> items, up to <total>", counting only rows with something to clean and only what can be cleaned. When every row is in use or kept: "Nothing to clean right now". On the right, two views: By category and By size.
- By category: groups largest first, each with a header (category icon in its color, name, and what the group can clean). When nothing in the group can be cleaned, the header shows the name alone, no size. Rows inside a group largest first. No group checkbox.
- By size: one flat list of every row, largest first, no headers.
- Each row: checkbox, icon tile, name, sub line, tag, size.
  - Sub line: the path shortened with ~ for one match; "<n> folders in <common parent>" (or "<n> folders" when that is / or ~) for several; ", <k> in use" added when some of them are in use. Full paths on hover.
  - Size: what the matches that are not in use hold. In-use and kept matches never count towards a row with something to clean, a group header, the header total, the selected total or the Overview total. A row with nothing to clean shows its real size on disk in text2, never "0 KB".
  - Tags: Safe, Rebuildable, Review first, or, when nothing in the row can be cleaned, In use or Kept (same style).
    - In use: open or running right now. Reasons: an app has it open ("<app> is open"), a process is running ("<process> is running"), a process is working inside the project ("<process> is working in this project").
    - Kept: a rule keeps it on purpose. Reasons: the newest simulator runtime per platform ("Newest iOS runtime (27.2)"), a runtime that could not be matched to one simctl knows ("Could not be matched to a simulator runtime"), a runtime used by a running simulator ("Used by a running simulator"), and a recent change ("Changed 3 days ago") when it comes with another keep reason. A recent change on its own puts the item in the kept-for-now group instead.
    - When a row has reasons of both kinds, In use wins: it is open right now, whatever else keeps it.
  - VoiceOver reads a row with nothing to clean as "<name>, <size>, in use, <reason>" or "<name>, <size>, kept, <reason>", for example "iOS runtime, 8.3 gigabytes, kept, Newest iOS runtime (27.2)".
  - Checkbox: checked when every selectable match is selected, a dash when some are, empty when none are. Clicking it selects every selectable match, or clears them all when it was checked or showed the dash.
- A row with nothing to clean is disabled: faded checkbox, quieter text and icon, its size in text2, the In use or Kept tag at full strength. It can still be opened to read why.
- Selection is kept per match, so the Folders list in the detail can pick single folders. Default selection: Safe and Rebuildable matches that are not in use are selected. Review first matches are never selected by default; the user ticks them. In-use matches cannot be selected, whatever their safety level. A new scan resets the selection to these defaults; switching sections keeps it.
- Clicking a row shows its detail; clicking the checkbox only toggles it. Up and down arrows move between rows (the list shows no focus ring; the row the arrows are on shows the selected fill), Space toggles the checkbox.
- Opening a category from Overview shows By category scrolled to that group.
- Bottom bar, always visible: "<selected> of <total> selected" (rows; a row with a dash counts as selected), then "Select all" and "Deselect all", then the selected total ("up to <size>") and "Review and clean" (disabled when nothing is selected).
  - Select all selects every Safe and Rebuildable match that is not in use, in every row and in both views. It never selects Review first matches (they are ticked one by one) and leaves ones already ticked as they are.
  - Deselect all clears the whole selection, Review first matches included.
  - Each is faded and disabled when it would change nothing.
  - When some rows are Review first, the bar adds "Review first items are ticked one by one".
  - Nothing in the bar wraps. When the list is narrow the hint goes first, then Select all and Deselect all move into a menu on the selected count (the count with a chevron down); the count, the total and "Review and clean" always show in full. At the smallest window (1100 × 700) the compact form shows.
  - Counts and totals cover only rows with something to clean. When there are none (every row in use or kept), the selected count, Select all and Deselect all are hidden, "Nothing to clean right now" shows in text2 where the total was, and "Review and clean" stays disabled.
- Keys: Cmd+A selects all and Shift+Cmd+A deselects all, while Cleanable is the active section and no text field has focus. In a text field Cmd+A selects its text as usual.
- Recently changed, kept for now: a group at the bottom, below both views, for every item held back only because it changed within the age limit (Settings, General). Collapsed by default, hidden when empty. Its header is a button with a chevron: "Recently changed, kept for now" and "<n> items, up to <total>"; VoiceOver reads the title, the count and the total, and whether it is expanded.
  - Each row: the rule's icon tile, the rule name, the path shortened with ~, "Changed 3 days ago" (DateText: "today", "yesterday", "<n> days ago"), a small "Clean anyway" button (VoiceOver: "Clean anyway, <name>") and the size.
  - "Clean anyway" moves the item into its category as a row of its own, with its normal tag and not ticked; VoiceOver announces "<name> added to cleanable items". Its sub line reads "Changed 3 days ago, included by you", and a "Keep for now" text button (also a VoiceOver action) moves it back. Select all never ticks it; the user does.
  - Items that are also in use for another reason (an open app, a process working in the project) stay in their row's in-use treatment, with no button.
  - The choice lasts until the next scan. Changing the age setting moves items between the group and their categories at once, without a scan.
- No items: "Your Mac is tidy" with the free space and Rescan (see "Empty, edge and error states"), unless the kept group has items.
- The row the keyboard is on has the selected fill and the selection border: 1.5 pt inside the row's rounded rectangle in text at 50%, 2 pt at 100% with Increase Contrast. Nothing moves.

## Item detail

A 380 pt panel beside the list, always showing the focused row (the first row when none is focused). The whole panel scrolls when it is taller than the window.

- Icon, name, sub line and the size large: the size on disk of every match, in text2 when nothing can be cleaned. One line under it in text2: "In use, nothing to clean here" or "Kept, nothing to clean here" when nothing can be cleaned, "Up to <size> can be cleaned" when only part can (the Space map's wording), none when all of it can.
- What it is (rule `explain`).
- After cleaning (rule `after`).
- How it is removed, in one sentence: by the tool's own command ("Cleaned by npm itself, the way npm recommends."), moved to the Trash ("so you can put it back"), or deleted directly for rebuildable items ("since millions of small files would make emptying the Trash very slow").
- When nothing can be cleaned: In use or Kept (the row's tag), with each reason on its own line.
- For rules with more than one match: Folders, one line per match, largest first, each with its own checkbox, the shortened path (full path on hover) and the size. An in-use folder cannot be ticked and shows its first reason under the path. Ticking folders updates the row checkbox.
- "Show in Finder" reveals the item, or the common parent when there are several.
- "Clean only this" replaces the selection with this row's ticked parts (folders or files ticked in the detail panel included) and opens Review. With nothing of the row ticked it takes all of its selectable matches, Review first ones included (the user picked this row). Review first parts the user ticked arrive in Review ticked; ones they did not tick arrive unticked, so the double confirmation stays. Going Back from Review restores the selection exactly as it was before. Hidden when nothing in the item can be cleaned.
- When a reason is an open app: "Quit <app>" (beside the other two buttons, or under them when the panel is too narrow) asks the app to quit normally (never force quit), then checks the matches it blocked again. Those that are now free and safe or rebuildable become selected.

## Review and clean

Opens from "Review and clean" on Cleanable, in its place (the sidebar keeps Cleanable). Each time it opens, the selected matches are planned again (CleanPlanner, with the scan's snapshot of running apps). Nothing is removed on this screen.

- Header: a back button (arrow left, in a 32 pt circle) to Cleanable and "Review and clean". Back keeps the selection, or restores the one from before "Clean only this" when Review was opened from there. A rescan that finishes while Review is open returns to Cleanable.
- Summary card: "Ready to clean", an "up to" line (14 text2) and the total that will be cleaned under it, "<n> items selected" (plan items), "Free now" and "Free after" with 40-segment bars (used, the part this clean frees in lavender, free), and "Your documents, photos and project code are never touched."
- Free after is honest: tool and direct removals count at once; items moved to the Trash count only when the Trash switch is on. When it is off and something goes to the Trash, a line under the total says "Up to <size> frees up when you empty the Trash".
- The plan grouped by how each item is removed, in this order, each group only when it has items:
  - "Review first": one row per review item with its own checkbox. An item arrives ticked when the user ticked it in Cleanable (in its row or in the detail panel), otherwise unticked. "Select all" and "Deselect all" sit on the right of the group's header (VoiceOver: "Select all review first items", "Deselect all review first items"), each disabled when it would change nothing. Unticked items are left out of the clean and of every total; the total, Free after and the Clean button follow every tick at once. Review's ticks are its own: Back to Cleanable keeps Cleanable's selection as it was.
  - "Cleaned by the tool itself" (safest way): the exact command as the sub line.
  - "Removed directly" (rebuildable): how to get it back.
  - "Moved to the Trash" (can be put back): what happens after cleaning.
  - "Needs an admin password" (not cleaned by Ununu): the exact Terminal command, selectable, with "Copy command". Never counted.
  - "Skipped" (left as is): the reason. Never counted.
- Rows outside Review first gather a rule's items ("<n> folders"). An item included with "Clean anyway" has a row of its own with the sub line "Changed 3 days ago, included by you", like any other item otherwise.
- Bottom bar: "Empty these from the Trash afterwards" (off by default), Back, and "Clean up to <size>" with the size that will actually be cleaned, disabled when nothing would be. With the switch on, right after the clean the items this clean moved to the Trash are deleted from it for good, and nothing else in the Trash is touched.

## Cleaning progress

Opens from "Clean up to <size>" on Review, in its place (the sidebar keeps Cleanable). The plan that runs is the Review plan without the Review first items left unticked. Every removal goes through CleanSession, CleanExecutor and the SafetyGuard final check.

- Header: "Cleaning".
- Card (gradient in light, flat in dark): "Cleaning", the size freed so far (plan sizes of the items cleaned so far, counting up), "removed of up to <total>" (both numbers are estimates until Done measures the disk), then "Progress" with a percentage and the 40-segment bar (plan sizes of the finished items, whatever their outcome).
- Under the bar, in 13 text2: "Each step finishes before the next one starts." After the first 5 seconds, once something finished, an estimate goes in front: "Less than a minute left. ", "About a minute left. " or "About <n> minutes left. ". A new estimate never shows more than 50% above the last one.
- Steps: one row per plan step, in run order. Status: an empty circle (waiting), the turning ring (running), a lavender disc with a check (done), alert-circle in peach (nothing in the step was cleaned), an empty circle in text3, a mark and never text (not started). Then the item tile, the rule name, the sub line and the size.
  - Sub line: "Running <tool> <args>" while a command runs, then "Cleaned by <tool>"; "Removed directly"; "Moved to the Trash"; the reason when the step failed; "Not started".
  - Command steps get a disclosure once their output is there (the tool's output arrives when it ends). Clicking the row, or Space when it has keyboard focus (the row is a button), shows the last 20 lines in 12 pt SF Mono on the surface color; closed by default.
- Bottom bar: "Step <n> of <total>" and "Stop after this step". Stop lets the running step go on to its end (all its items, or its command until it exits by itself; a command is never terminated) and starts nothing after it; the button then reads "Stopping after this step" and is disabled, and the text under the progress bar reads "Finishing <step name>, then stopping".
- While cleaning the sidebar is faded and does not navigate, Cmd+1 to Cmd+5 and Rescan do nothing, and quitting or closing the window shows "Ununu is cleaning", "The step that is running finishes, then Ununu stops and quits. Nothing after it starts.", with "Stop after this step" (stops, then quits once the run has ended) and "Keep cleaning" (also Escape).
- When the run ends, Done opens. When the session fails (free space unreadable before the clean, or the history entry not saved), Done opens too, with the error as its first line.

## Done

- Header: "Done", or "Stopped" when the run was stopped.
- Card: "Freed", the measured gain from the history entry (counting up), "measured on your disk", "Free before" (Finder's figure when the clean started) and "Free now" (the live Finder figure) with their bars, the freed part in lavender, then each explanation of the history entry on its own line in 13 text2. With no gain and no explanation: "Nothing was freed. See History for each item."
- What happened: the same step rows in their final state. Sub lines: "Cleaned by <tool>", "Removed directly", "Moved to the Trash", "Moved to the Trash and emptied" (", <n> left as is" when some items of a done step were not cleaned); the reason for a failed or skipped step; "Not started" for one that never ran.
- Bottom bar: on the left in 14 text2, "To get it back: <hint>" when one cleaned rule has a regenerate hint, "Some folders come back when you use them again. History shows how." when several do, nothing otherwise. Then "Show history" (opens History) and "Done" (back to Overview). Both scan again, since the disk changed; so does picking another section in the sidebar.
- The selection is cleared after a clean.

## Space map

A squarified treemap of the last scan (design/source/Map.html). Read-only: nothing can be removed from the map in v1. Opening it never starts a scan.

- Data: the overview and retained tree ScanController already holds (the cached scan at launch, the fresh one after a scan), and the rule matches for cleanable bytes. The retained tree goes 5 levels below the data root and keeps folders of 10 MB or more.
- All folders: one tile per Overview area with bytes (the same names), plus Free. Areas of 0 bytes and Snapshots (unmeasured) are left out.
- Below an area: each place the area starts (its roots, from the same assignment the Overview sizes come from). A root that only holds the area (a path map prefix such as ~/Library or /Applications, the home folder, the data root) shows its children; a root found by a rule of its own (a project, a dot folder in the home folder, another user's folder) shows as itself. Several roots merge into one level. Folders show only the bytes of their own area: inside ~/Library/Caches, Homebrew belongs to Developer tools and is left out. System and macOS managed also has a "macOS managed" tile for the used space on macOS's own volumes, which the scan cannot see into.
- Any level shows at most 12 tiles. Children under 1% of the level, those beyond 12, and the level's loose files when they reach 1%, gather in one "Other" tile, which cannot be drilled into. A folder with no retained children of its area is a leaf: it can be selected, not drilled into.
- Cleanable bytes of a tile: matches not in use and not in a never rule, under the tile's paths and in its area, each path once and none inside another counted path.
- Path row: the volume name ("Macintosh HD"), "All folders" and each drilled level, with a chevron between them; earlier parts are text2 links (VoiceOver: "Go to <name>"), the last is Medium text. On the right, a 16 × 10 hatched swatch (text2 and text3 stripes, radius 3) and "Cleanable part". It always fits on one line: when it does not, the swatch goes first, then the levels between "All folders" and the last two gather in a "…" menu, then everything between the volume and the current level does. The volume never shrinks; a long current name shortens in the middle. Without Full Disk Access the No Full Disk Access notice shows above the map (see Edge states).
- Tiles: 8 pt gaps, none at the edges, radius 14, filled with the colour of their area (Map.html variant "bold", tokens map* in design/tokens.json, light / dark):
  - Developer tools blue #1485FF / #0A84FF, ink text. Your projects teal #30B0C7 / #40C8E0, ink text. Apps green #34C759 / #30D158, ink text. Library and app data orange #FF9500 / #FF9F0A, ink text. Downloads yellow #FFCC00 / #FFD60A, ink text. Your files cyan #32ADE6 / #64D2FF, ink text. Creative tools pink #FF2D55 / #FF375F, ink text.
  - System and macOS managed, Other users, Trash, Snapshots, every "Other" tile and "macOS managed": neutral #3A3D46 / #4A4946, white text. Never purple or indigo, since lavender means cleanable.
  - Below the top level every tile takes the colour of the area it belongs to. Free is transparent with a 1.5 pt dashed line.
  - The size (ByteSize) in Light (64 over 90,000 pt², 48 over 50,000, else 36; under 80 pt tall 20 with a 12 unit, in a row with the name) in ink or white, the name in 13 ink or white at full strength (faded names fall under 4.5:1). Tiles under 80 pt tall and under 190 pt wide drop the name.
  - The cleanable part is a band at the top of the tile: inset 6, radius 8, height the cleanable share of the tile's inner height (minimum 34), filled with white hatching (135 degrees, 5 pt stripes of white 34% and 12%). The pill sits inside it, inset 6 (12 from the tile's top and right), white with ink text: "<size> cleanable", or only "<size>" under 160 pt wide. The band's height follows the tile through the drill animation. Tiles under 80 pt tall show no band and no pill.
  - The cleanable figures (the band, the pill, the hover line, "Up to <size> can be cleaned" and the lavender bars in the detail panel, and "See cleanable items") come from the same list as Cleanable, with the age setting and "Clean anyway" applied. They change at once when either changes, without a scan and without building the map again, and the map's cleanable total always equals Cleanable's header total and Overview's "Ready to free".
  - What does not fit is left out, never clipped. Hover shows the area's name (areas and Other), the path or the area's paths, the size, and "<size> cleanable" when there is any.
- Clicking selects (a 1.5 pt inner border in the tile's text colour at 50%, 2 pt at 100% with Increase Contrast; the tile keeps its size and place); clicking the selected tile again, or double-clicking, drills in when it has children. Going back selects the tile left without opening it again: one click on it only picks it, a second click (or a double-click) opens it. Ways back up, from any depth: a path part goes to that level; Escape, the mouse back button and the trackpad swipe (fingers to the right, as "Swipe between pages" is set in System Settings) go up one level; VoiceOver's escape gesture does too; clicking Space map in the sidebar (or Cmd+3) while on the map goes back to All folders. A new scan keeps the level; when a folder of the path is gone, the map shows the nearest parent that still exists. From the keyboard the map is one control, with no focus ring: Tab reaches it, the arrows move to the nearest tile that way and select it (the same border), Return or Space drills in, Escape goes up, and Tab moves on to the detail panel. On opening, the largest tile that is not Free is selected. Drilling grows the tile to fill the map (0.25 s ease out), then the new tiles fade in; with Reduce Motion a 0.2 s cross fade.
- Names: simulator runtime folders (a `*.asset` folder under a MobileAsset simulator runtime folder, a `*.simruntime` bundle under CoreSimulator, a mounted runtime under /Library/Developer/CoreSimulator/Volumes) show as "iOS 27.2 simulator", "watchOS 11.0 simulator" and so on: from the folder's Info.plist (platform and version), else from `xcrun simctl runtime list -j` (run at most once per scan, stopped after 5 s), else "Simulator runtime". The real path stays in the tooltip and Show in Finder. When the same folder name appears more than once at one level, the owner follows in plain words: "CoreSimulator (your user)" for a folder in the home folder, "CoreSimulator (all users)" for one in /Library, otherwise the parent folder's name in parentheses.
- Breadcrumb links and tiles that can be drilled into show the pointing-hand cursor on hover.
- Detail panel (340 pt): a 10 pt dot in the area colour (none for Free) and the name, the size large, "Up to <size> can be cleaned" when there is any, up to 6 bars of its children (the 5 largest and Other when there are more), filled with the child's area colour (the gathered Other bar with the tile's), lavender when that child has cleanable bytes. "See cleanable items" (when there are any) opens Cleanable By category with the largest rule row under it focused; "Show in Finder" reveals the folder, or an area's first root, and is hidden for Free, Other, macOS managed and System and macOS managed. Free shows "Space you can use right now." and nothing else.
- No scan yet: placeholder tiles pulsing like Overview's placeholders, the panel empty. While a scan runs the last map stays; the new one replaces it when the scan finishes, on the same path when it still exists, else on All folders.

## Large files

The user's own big files, anywhere in the home folder. This is the only place where personal files are shown. Ununu only looks when the user opens this screen, and it never selects anything: nothing here is preselected or removed in bulk.

- Search: regular files of 100 MB or more (allocated) in the home folder, read-only, the same walk as the disk scan (stays on the volume, never follows symlinks). Skipped: ~/Library, ~/.Trash, the insides of packages and bundles, cloud-only placeholders (never downloaded), and everything at or below a current rule match (that belongs to Cleanable). Hard-linked files are listed once. Virtual machine bundles (.pvm, .utm) are one item with their whole size. Dates: the last opened date from Spotlight (kMDItemLastUsedDate, only for files Spotlight indexed). Without one, the newest of the dates that exist among kMDItemDateAdded (else the file system's added date), the creation date and the modification date, so a file changed recently never looks old.
- When it runs: on the first open in an app session, again on open when the result is older than 10 minutes, and on the next open after a clean. Leaving the screen cancels a running search. While it runs: the Overview placeholder rows and "Looking through your home folder, <n> files so far".
- Two views, in a segmented control: "Large" (files over the chosen size, largest first) and "Not opened in a year" (files of 100 MB or more whose open date, or else fallback date, is over 365 days ago). Left of the segmented control a menu button (32 pt, the SecondaryButton look with a Tabler chevron-down) reads "Over 500 MB" and offers "Over 100 MB", "Over 500 MB" and "Over 1 GB". The default is 500 MB, kept in SettingsStore; it applies to Large only and is faded while Not opened in a year shows, which keeps its 100 MB floor. The sub line follows it: "Your own files over <size>. Ununu only shows them and never selects them for you." Big number: the total of the view and "in <n> files".
- Rows: type icon, name, the folder shortened with ~, "Opened <relative>" (open date), "Added <relative>" (added or creation date) or "Changed <relative>" (modification date), and the size. Click selects one row (Escape clears it); the selected row shows Show in Finder and Move to Trash in place of the when column. From the keyboard the rows are one list: the list shows no focus ring, the arrows move between rows (the row they are on shows the selected fill; the selected row also has the selection border, 1.5 pt inside the row in text at 50%, 2 pt at 100% with Increase Contrast), Return selects, Escape clears, and Tab reaches the two buttons.
- Move to Trash: only a path this session's search returned, still a regular file (or a listed VM bundle), inside the home folder, and not on the docs/04 deny list (read-only check). No confirmation dialog. Free space is read before and after, and one history entry with one item is written: rule id "large-file", rule name "Large file", method trash. The row fades out and the totals update; on failure the reason shows under the row and the row stays.
- Without Full Disk Access the No Full Disk Access notice shows above the list (see Edge states).
- Empty: "No files over <size> in your home folder." / "Nothing over 100 MB that you have not opened in a year."

## History

Every clean, and every Large files Move to Trash, from history.json (newest first). Nothing here changes the numbers: it is a record.

- Left column (400 pt): "Freed in total", the sum of measured gains over all entries (a negative gain counts as 0), then "over <n> cleans since <Month>" ("<Month Year>" when the first clean is not this year), or "in 1 clean on <Month Day>". Then one row per run, newest first: the date ("Today, 15:20", "Yesterday, 09:10", "November 18", with the year when not this year), "<n> items" (what was cleaned) or "1 large file", ", stopped" when stopped, and the measured gain. The newest run is selected when the screen opens; Done's "Show history" opens with that run selected.
- Right column: the date and "<gain> freed", "Free space was <before> before and <after> after." (Finder's figures, rounded down, stored on each entry; entries written before those figures were stored keep "Measured on your disk: <before> free before, <after> after.", really free space), then each explanation of the gap. Then one row per rule (items of a rule with the same state together, " (<n> folders)" when several and every one is a folder, " (<n> files)" when every one is a file, " (<n> items)" when mixed; a Large file shows its file name and type icon), largest first, items not cleaned after the rest.
- Sub lines: "Cleaned by <tool>"; "Removed directly. To get it back: <hint>" (or "Removed directly"); "In the Trash" with Put back (the Trash path is checked when the screen shows); "Moved to the Trash and emptied"; "Emptied from the Trash"; "Put back <when>"; or the reason it was not cleaned, in text3.
- Put back: every item of the row still in the Trash goes back through HistoryStore.putBack, which never overwrites anything. A conflict is said in plain words under the row ("Something new is already at ~/Library/Caches/x, so it was left in the Trash.") and the other items still go back. The total freed does not change. Afterwards Overview, Cleanable, Space map and Large files refresh on their next visit.
- Empty: "No cleans yet. Everything Ununu removes will be listed here."

## Settings

A separate window (Cmd+, and the app menu), 720 × 640, not resizable: the signature gradient in light, flat #1F1E1D in dark. Five tabs at the top (88 × 56, radius 12, a Tabler icon over a 12 pt label; the open one in the selected fill): General, Scanning, Rules, Access, About. It opens on the last used tab. Each tab is a column of sections 28 pt apart: a title with a sub line, then a bordered list box (52 pt rows, lines between rows) or a control on the right. Every setting lives in one SettingsStore (UserDefaults), the only place the app reads settings from.

- General:
  - Appearance ("How Ununu looks"): Automatic, Light or Dark, applied to every window at once.
  - App updates: not shown in version 1.0.0 (`AppFeatures.appUpdates` is false until Sparkle is built in). App updates arrive with a later version.
  - Leave projects alone if changed in the last ("Cleanable keeps them apart until you clean them anyway"): a menu with 3, 7, 14, 30 or 60 days, default 14. Project rules at the default of 14 days take this value; a project rule with its own longer threshold (Python environments, 30 days) keeps it unless the choice is longer. A change applies to Cleanable at once, without a new scan, and does not mark the scan results stale.
  - History ("Ununu keeps your last 200 cleans"): SecondaryButton "Clear history", disabled when there is none. It asks first in a native alert: "Clear all history?", "Items in the Trash stay there, but Ununu can no longer put them back for you.", with "Clear history" (destructive) and "Cancel". Clearing deletes history.json and any history-unreadable files; History shows its empty state.
- Scanning:
  - Project folders ("Where Ununu looks for code projects"): each folder with its path shortened with ~ and a remove button, then "Add folder" (folders only). Defaults: whichever of ~/Desktop, ~/Documents, ~/Developer, ~/Projects and ~/Code exist. Removing the last one is allowed; then no projects are found. They reach the rule matching as MatchContext's project roots.
  - Never touch ("Never offered for cleaning or listed in Large files"): the same list, "Nothing excluded" when empty. A rule match equal to or inside one of these folders is dropped before it reaches the app (whole path components, so ~/Desktop/sample-app2 is not inside ~/Desktop/sample-app), and Large files skips them. Their sizes still count in Overview and the Space map, so totals stay true.
  - Any change here marks the scan results stale (StaleTracker, below): Overview says "Settings changed", and the next visit to Overview, Cleanable or the Space map (or closing Settings while one shows) scans again. Large files searches again on its next open.
- Rules:
  - Rule library ("Built into this version of Ununu"; "What Ununu knows how to clean" once rule updates are on): Version, Rules (the count) and Last checked (a relative time, or Never).
  - Updates: shown only when a trusted rules key is compiled in (`AppFeatures.ruleUpdates`), so not in version 1.0.0; rule updates arrive with a later version. Then ("New rules from ununu.app, when you check"): Ununu never checks on its own, and "Check now" runs the signed update check at once ("Checking" while it runs). The result: "Up to date", "Updated to <version>, <n> rules", or the reason in plain words ("Could not reach ununu.app", "The update was not signed correctly, so it was ignored"). An update marks the scan results stale.
- Access: Full Disk Access ("Lets Ununu see every folder, so sizes are complete"): a lavender dot and "Granted", or a peach dot, "Not granted" and "Open System Settings" (the same pane as onboarding). Updates live while the tab is open.
- About: the Ununu symbol, "Ununu", "Version <version> (<build>)", "A free app by Vissor", and the links "ununu.app" (the website) and "Source code" (the repository on GitHub), side by side under it. Both open in the browser.

## Item icons

The item tiles (Cleanable rows at 40 pt with a 20 pt mark, the item detail at 56 pt with a 28 pt mark, Review rows, Cleaning and Done step rows, History rows) keep the raised fill and the 1 pt line border, and show the first of these that applies to the item's rule:

1. The installed app's own icon, from the rule's inUse bundle ids (patterns such as com.adobe.Photoshop.* included), when one of those apps is installed. It fills the tile inside its border, untinted. Icons are looked up through Launch Services (patterns: a one-time read of /Applications, one folder down, and ~/Applications) and cached per bundle id for the app session.
2. The tool's brand mark, from one of these sources (BRAND-SOURCES.md lists every mark, its version or file, and its license):
   - Simple Icons (CC0): one path in its brand colour, at the mark size. Generated into BrandMarks.swift.
   - Iconify "logos" (CC0): Visual Studio Code, Slack, Microsoft Teams, Microsoft Edge and Playwright, full-colour SVGs at the mark size, no tint. Generated into Assets.xcassets/Brands.
   - The Adobe marks are Iconify logos too (CC0), drawn like the others: Premiere Pro (`adobe-premiere`) for the Adobe media cache, Lightroom (`adobe-lightroom`) for the Camera Raw cache, and the Adobe mark (`adobe-icon`) for Adobe leftovers. The Iconify set has no Creative Cloud logo.
   - The Maxon mark (official brand asset) for Maxon leftovers and the Redshift cache.
   scripts/generate-brand-marks.mjs imports the Simple Icons and Iconify marks the mapping uses, at pinned versions. Marks are never drawn by hand.
3. The category's Tabler icon in text2, for rules with no tool of their own (logs, install files, downloads, backups, generic leftovers, app updater caches).

The mapping from rule id to app, brand or category lives in the app (RuleIcons.swift), not in rules.json. Tests fail when a rule has no entry, when an entry names a Simple Icons slug BrandMarks lacks or an asset the catalog lacks, or when BRAND-SOURCES.md does not list a mark. Contrast rule: a Simple Icons brand colour is used only when its contrast ratio against the tile background (raised, per appearance) is at least 2:1; otherwise the mark is drawn in the text colour. So a black mark stays black in light mode and turns text-coloured in dark mode, and a pale yellow one does the opposite. The Maxon mark follows the same rule with its own files: the red primary where it passes 2:1 (it does on both tiles), else the black mark on light tiles and the white one on dark. Iconify logos have no contrast rule. Large files keep their type icons, and Overview category rows and the Space map keep their category icons. Brand marks and app icons appear only inside these tiles; the interface's own icons stay Tabler.

## Stale results

StaleTracker (no I/O) decides what each screen refreshes on its next visit; AppModel feeds it events and acts on the answer.

- A Scanning setting changed, or the rules were updated (the age setting in General applies at once and needs no scan): Overview, Cleanable and the Space map scan again on their next visit, and Overview's status says "Settings changed" until that scan starts. Large files searches again on its next open.
- A clean finished, a Put back, or Full Disk Access was granted: the same, without "Settings changed". (Leaving Done scans at once; a grant rescans at once unless a scan or clean is busy.)
- A Large files Move to Trash: nothing goes stale. The list updates in place and the file is still in the Trash; only free space is read again.
- Any scan that starts clears the scan mark and "Settings changed". The Large files mark is used up by its next open. History never needs one: it reads history.json when it opens.

## Menu bar (v1.1 candidate)

Free space in the menu bar and a gentle notice when free space drops below a threshold. Not in v1.

## Empty, edge and error states

Every state is built from the existing vocabulary; none adds a visual style. Copy below is exact.

Shared pieces

- Notice row: every banner. 44 pt tall, radius 12, surface fill, a 1 pt line border, no shadow, no coloured edge or stripe. A Tabler icon in text2 (18 pt), the text in 13 text, and an optional TextButton on the right. It sits under the header with the screen's content padding and pushes the content down; nothing overlaps. It fades in and out in 0.2 s. At most one notice per screen, in this order: scan failed, then no Full Disk Access, then almost full.
- Message state: full-screen empty or error content, centred. A line in 15 Medium, an optional second line in 14 text2, and an optional button 20 pt below.
- Error text, such as "Scan failed", is in the text colour: peach #FF905B is under 3:1 as text in light, so it is used only for marks such as the alert-circle, never for text or whole surfaces. The technical error goes to the log (os.Logger), never to the UI.

States

1. No Full Disk Access (at launch, or revoked while the app runs). A notice on Overview, Cleanable, Space map and Large files: lock icon, "Ununu cannot see every folder, so sizes may be lower than they really are.", TextButton "Allow Full Disk Access", which opens the same Privacy and Security pane as onboarding. It is the only place this message appears, so it is never shown twice. The status is polled once a second, only while Ununu is the active app, and once as soon as it becomes active; never in the background. Onboarding keeps its own check. Granted: the notice fades out and a rescan starts (on the next visit if a scan or clean is busy). Revoked: the notice appears and the current results stay as they are.
2. Your Mac is tidy (scan finished, 0 bytes cleanable that are not in use; design/screens/OverviewTidy.png).
   - Overview: in the dial, a 56 pt green circle (token success, #34C759 / #30D158) with a white Tabler check (stroke 2.4), 14 below it "Your Mac is tidy" (22 Medium) and "<free> free on your disk" (14 text2, the free space rounded down, no full stop). Ticks show used and free only, and there is no lavender end dot. The category rows show the rule library's categories in the usual order (Developer, Downloads, Apps, AI tools, Leftovers, Creative, then Browsers and System; at most six), each with a 20 pt green circle and a white check (stroke 3) in place of the size. The legend shows Used and Free only; under it, in place of Review and clean, "Nothing to clean right now. Ununu checks again on every scan." in 13 text2. The circle scales in from 0.8 with a 0.3 s ease out when the done state appears; with Reduce Motion it fades in.
   - Cleanable: the same 56 pt green circle, "Your Mac is tidy", "<free> free on your disk." and SecondaryButton "Rescan". Rows that are fully in use still show as a list above it, under "In use right now", so the user sees why.
3. Scan failed (the disk scan throws, or the volume cannot be read; a cache that only failed to save does not count). Overview status, in the text colour: "Scan failed". With a cached scan: it stays on screen, with a notice on Overview and the Space map (alert-circle icon): "The last scan could not finish. Showing the scan from <relative time>." and the TextButton "Try again". Without a cache: no matching runs; the Overview card shows the message state "The scan could not finish." / the reason in plain words / PrimaryButton "Try again"; Cleanable and the Space map show the same message state. Plain reasons: "Your disk could not be found.", "Ununu was not allowed to read your disk.", "Something stopped it before it was done."
4. Rules could not load. An updated rules file that fails to load or verify is set aside and the bundled rules are used silently; Settings > Rules then lists "Source: Using the built-in rules" and nothing else mentions it. If the bundled rules also fail: Overview shows the sizes with no cleanable part (used and free ticks, the free space with the subtitle "free") and the status "Rules could not load"; Cleanable shows the message state "Ununu could not load its rules, so it cannot suggest anything to clean." / "Your disk sizes are still correct." / SecondaryButton "Try again", which reloads the rules and matches again without a disk scan.
5. Almost full: free space under 5 GB, or under 2% of the disk. Overview only shows a notice (alert-triangle icon): "Only <free> free. macOS needs some room to work well." (free space rounded down) with the TextButton "See what can go", which opens Cleanable. Never words like critical, danger, risk or junk.
6. Tools and commands. A missing tool: the item detail names it: "<tool> is not installed, so it is moved to the Trash instead." or, for rebuildable items deleted directly, "<tool> is not installed, so it is deleted directly instead." A failed command: marked failed in Cleaning and Done with its output; the other steps continue.
7. History file unreadable. If history.json exists but cannot be decoded, it is renamed to history-unreadable-<yyyy-MM-dd-HHmm>.json in the same folder (a second one in the same minute gets "-1"), never deleted, and a fresh history starts. History shows a notice (alert-circle icon): "Older history could not be read. It was kept as a file in Ununu's folder." with the TextButton "Show in Finder", which selects the kept file. The notice shows until the next clean finishes.
8. Small guards. Rescan while a scan runs is ignored (the button is disabled, and ScanController ignores it too). A scan cache from an older schema is never loaded, so it is discarded silently and replaced by the new scan. An item gone between the scan and the clean is skipped by the executor; its Cleaning and Done sub line reads "Already gone".
