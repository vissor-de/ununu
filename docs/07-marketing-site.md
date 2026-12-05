# 07 Marketing site (ununu.app)

Purpose: explain Ununu in seconds, earn trust, deliver the DMG. The site is planned and not in this repository; this document describes what it will hold. No smooth-scroll libraries, native scrolling only. No underlined links in navigation, header or footer.

## Hosting

Static site on Cloudflare (same stack as the Vissor site). Also serves `rules/v1/rules.json`, its signature, `appcast.xml` and the DMG files (or the DMG from Cloudflare R2 if size limits require it).

## Pages

### Home
1. Hero: what Ununu does in one line, free forever, Download for Mac button (shows the version and "macOS 14 or later").
2. The problem: the full-disk moment everyone knows, in two or three sentences.
3. How it works: Scan, Recognize, Explain, Protect, Clean, with a real screen for each.
4. What it knows: a strip of tools it understands (npm, pnpm, Xcode, Docker, Adobe, Figma, browsers, AI apps), linking to the full list.
5. Trust: Trash by default, nothing leaves your Mac, in-use items protected, measured results.
6. Free forever: one honest paragraph on why (a Vissor contribution to the community).
7. Download again, plus Vissor credit.

### What Ununu cleans
Generated from the live `rules.json`: every rule with name, category, safety level and plain explanation. Searchable. This is both documentation and proof.

### Safety
The safety levels, the never-touched list, how removal works, history and undo. Written for non-technical readers.

### Changelog
Versions with dates and changes, from CHANGELOG.md. Once app updates arrive in a later version, the same notes feed Sparkle.

### Download
Direct DMG link, version, file size, macOS requirement, checksum, short install steps (open DMG, drag to Applications, grant Full Disk Access).

### Privacy
Short and literal: version 1.0.0 sends nothing at all and never sends anything about your files; no cookies or tracking on the site. Signed rule updates and app updates arrive with a later version, and the page says what they send when they do.

### Imprint (Impressum)
Imprint data: see the site.

### Source
Link to the GitHub repository (https://github.com/vissor-de/ununu) and how to contribute rules.

## Language

English at launch. German later under `/de` if wanted, same as the Vissor site.

## Footer

Links: What it cleans, Safety, Changelog, Privacy, Imprint, Vissor.
