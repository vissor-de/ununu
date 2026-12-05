# 02 Scan engine

The scan engine measures where disk space is used. It has one hard requirement: the numbers must be correct. A cleaner that shows 20 GB and frees 8 GB loses trust immediately (this happened in the original manual session with pnpm).

## Two scan types

1. Overview scan: the whole startup volume in one full walk, grouped into the areas the Space map shows (05). The dial counts the bytes scanned so far while it runs.
2. Rule scan: checks every rule in the rule library (see 03) against its target paths and reports matches with sizes. This produces the cleanable results.

They run one after the other: the walk first ("Scanning"), then the rules are matched against the finished walk and the in-use checks run ("Finding"). The cleanable results fill in as rules finish.

## Measuring size correctly

- Use allocated size on disk, not logical file size. Sparse files and compressed files make logical size wrong. The walker reads `ATTR_FILE_ALLOCSIZE` through `getattrlistbulk(2)`.
- Hard links: count each file once. Track `(device, inode)` pairs during a scan; a file seen again adds 0. This fixes the pnpm store case, where node_modules folders link into one shared store. Files that are also linked from outside a match (for example pnpm projects linking into the shared store) are reported as shared, not as space that removing the match would free.
- APFS clones: cloned files share blocks, and deleting one clone frees nothing until all copies are gone. This cannot be detected cheaply per file. Handling: estimates are labelled "up to", and the real gain is always measured after cleaning (see below).
- Purgeable space: macOS may count some space as available that is not free yet. Free space is shown everywhere as Finder shows it, the figure for important usage (`volumeAvailableCapacityForImportantUsageKey`). Explaining purgeable space in the app is planned, not built in 1.0.0.
- Snapshots: local Time Machine and system update snapshots hold deleted data. The scan lists them with `tmutil listlocalsnapshots /`. Their size cannot be measured reliably from user space, so no size is shown for them; the Done screen says when snapshots can still hold deleted files. Showing snapshots as an item of their own is planned.
- System Data: the grey "System Data" bar in macOS settings confuses everyone. Ununu shows one area for it, "System and macOS managed", with a "macOS managed" tile for the used space on macOS's own volumes, which the scan cannot see into. A finer breakdown (VM and swap, Preboot leftovers) is planned.

## Real gain, measured

Before a clean, read the volume's available capacity. After the clean (and after Trash is emptied, if the user chose that), read it again. The result screen shows this measured number, not the estimate. If the two differ a lot, show why (clones, Trash not emptied, snapshots holding data).

The gain uses really free space (the volume's available capacity), never the "available for important usage" figure, so purgeable space cannot inflate it. It may be negative when apps wrote data during the clean. The explanations, in this order and only when they apply:

- Items went to the Trash: "<X GB> went to the Trash. It frees up when you empty the Trash." (one decimal, 1 GB = 1,000,000,000 bytes)
- Local snapshots exist after the clean: "Time Machine snapshots can still hold deleted files until macOS removes them."
- Directly deleted and command-cleaned items add up to more than twice the measured gain: "Some files shared space with copies, or apps wrote new data during the clean."

## Speed

- Directory walking with `getattrlistbulk(2)` (BulkReader.swift). Target: a 500 GB disk with a few million files in under 60 seconds on Apple Silicon.
- Parallel walking through one shared work queue across all depths, read by worker threads, capped to the number of performance cores.
- Stay on one volume (no crossing mount points), like `du -x`.
- The last scan is cached on disk (`last-scan.plist`) so the app opens instantly with the previous result while a fresh scan runs.

## Permissions

- Without Full Disk Access, macOS silently hides protected folders (Mail, Messages, Safari, many Containers). The scan would undercount without telling anyone. This is the bug from the manual session where `du` printed nothing for protected paths.
- Ununu detects whether it has Full Disk Access by trying to open five protected paths in the home folder: the TCC database, `Library/Safari`, `Library/Mail`, `Library/Containers/com.apple.Safari` and `Library/Messages`. Access counts as granted when any of them opens. Without it, a notice says that some folders could not be read.
- Onboarding flow for granting access is in 05.

## What the engine returns

For every scanned node: path, allocated size, item count, last modified date of the newest item inside (needed for staleness checks), owner (user or root), and whether it was fully readable.

For every rule match: rule id, path, size, newest modification date, in-use state (see 04).

## Not in scope for the engine

- Duplicate detection.
- Content inspection (the engine never opens or reads file contents, only metadata).
