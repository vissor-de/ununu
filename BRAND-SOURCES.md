# Brand sources

Every brand mark Ununu draws in its item tiles, where it comes from, and its license. The marks themselves remain trademarks of their owners; Ununu shows each one only to say which tool an item belongs to. Item tiles show an installed app's own icon first (read from the app on the Mac, not shipped), then one of these marks, then the category's Tabler icon. The mapping is app/Ununu/ItemIcons/RuleIcons.swift.

## Simple Icons

- Source: the simple-icons npm package, version 16.39.0, https://simpleicons.org
- License: CC0 1.0 (public domain). Notice: app/Ununu/Resources/SimpleIcons-LICENSE.txt
- Imported by scripts/generate-brand-marks.mjs into app/Ununu/ItemIcons/BrandMarks.swift (path data and brand colour).

| Slug | Title |
|---|---|
| `android` | Android |
| `arc` | Arc |
| `brave` | Brave |
| `bun` | Bun |
| `claude` | Claude |
| `cocoapods` | CocoaPods |
| `cursor` | Cursor |
| `davinciresolve` | DaVinci Resolve |
| `discord` | Discord |
| `docker` | Docker |
| `electron` | Electron |
| `figma` | Figma |
| `firefoxbrowser` | Firefox Browser |
| `go` | Go |
| `googlechrome` | Google Chrome |
| `gradle` | Gradle |
| `homebrew` | Homebrew |
| `huggingface` | Hugging Face |
| `javascript` | JavaScript |
| `jetbrains` | JetBrains |
| `lmstudio` | LM Studio |
| `nextdotjs` | Next.js |
| `nodedotjs` | Node.js |
| `npm` | npm |
| `ollama` | Ollama |
| `pnpm` | pnpm |
| `puppeteer` | Puppeteer |
| `python` | Python |
| `rust` | Rust |
| `safari` | Safari |
| `spotify` | Spotify |
| `swift` | Swift |
| `typescript` | TypeScript |
| `uv` | uv |
| `xcode` | Xcode |
| `yarn` | Yarn |

## Iconify logos

- Source: the @iconify-json/logos npm package (the "SVG Logos" set by Gil Barbara), version 1.2.21, https://github.com/gilbarbara/logos
- License: CC0 1.0 (public domain).
- Imported by scripts/generate-brand-marks.mjs as SVG imagesets in app/Ununu/Resources/Assets.xcassets/Brands (brand-logo-<name>), drawn in full colour.
- Adobe: Premiere Pro (`adobe-premiere`) for the Adobe media cache, Lightroom (`adobe-lightroom`) for the Camera Raw cache, and the Adobe mark (`adobe-icon`) for Adobe leftovers. The set also has Photoshop, Illustrator, After Effects and InDesign; they are not imported because no rule uses them. It has no Creative Cloud logo, so Adobe leftovers use the Adobe mark.

| Iconify name | Asset |
|---|---|
| `adobe-icon` | `brand-logo-adobe-icon` |
| `adobe-lightroom` | `brand-logo-adobe-lightroom` |
| `adobe-premiere` | `brand-logo-adobe-premiere` |
| `microsoft-edge` | `brand-logo-microsoft-edge` |
| `microsoft-teams` | `brand-logo-microsoft-teams` |
| `playwright` | `brand-logo-playwright` |
| `slack-icon` | `brand-logo-slack-icon` |
| `visual-studio-code` | `brand-logo-visual-studio-code` |

## Devicon

- Source: Devicon (MIT). Not used: every logo above was in the Iconify set.

## Maxon

- Source: official Maxon brand asset, design/brand-marks/maxon-primary.svg, maxon-black.svg and maxon-white.svg.
- Assets: `brand-maxon-primary`, `brand-maxon-black`, `brand-maxon-white` (SVG imagesets in Assets.xcassets/Brands). The primary (red) mark is used wherever it passes 2:1 against the tile; otherwise black on light tiles and white on dark ones.

## App icon

The app icon itself is Ununu's own artwork (app/Ununu/AppIcon.icon), not a third-party mark.

## Trademarks

Product names and logos shown in Ununu are trademarks of their owners. Ununu uses them only to identify the tools it cleans up after. It is not affiliated with or endorsed by any of them. The marks are not covered by the GPL: the GPL covers Ununu's own code and artwork, and each mark keeps its own terms and its owner's trademark rights.
