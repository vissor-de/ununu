# Ununu design tokens v0.3

The tokens of the app, from design/tokens.json, the one source. The colour tables below are generated from that file; `swift scripts/generate-colors.swift` turns it into the app's colour sets.

## Principles
- No shadows anywhere. Depth comes from surface steps and 1 px lines.
- Every screen ships in light and dark.
- Nested radius rule: inner radius = outer radius minus inset.
- Type: Geist only (Google Fonts, weights 300 to 600). No Geist Mono. Numbers use tabular figures (font-variant-numeric: tabular-nums).
- Layout: airy, few elements per screen, never crowded.
- Icons: Tabler outline, stroke 1.5. 20 px in navigation, 18 px inline, 16 px in small controls.
- Tool logos: Simple Icons and the Iconify "SVG Logos" set (both CC0), imported at pinned versions (BRAND-SOURCES.md). Installed apps use their real macOS icon at runtime.

## Neutrals
Dark is warm charcoal with no blue cast. text3 is only for non-text elements (icon strokes, lines, tick marks, disabled controls, placeholder text in empty fields); real text uses text or text2 (design/README.md "Contrast").

| Token | Light | Dark |
|---|---|---|
| canvas | #EFEFF2 | #141413 |
| window | #FFFFFF | #1F1E1D |
| sidebar | #F7F7F9 | #1A1918 |
| surface | #F7F8FB | #262624 |
| raised | #FFFFFF | #2B2A27 |
| selected | rgba(28,31,39,0.06) | rgba(255,255,255,0.07) |
| line | #ECECF0 | #2E2D2A |
| lineStrong | #E2E3E8 | #3A3935 |
| text | #1C1F27 | #F5F4EF |
| text2 | #71737D | #A6A39A |
| text3 | #A2A4AD | #6E6C66 |
| gradientBase | #F9FAFC | #242321 |
| gradientBorder | #EAEBFB | #2E2D2A |
| gradientWindowBase | #FBFBFD | #1F1E1D |
| dialRing | #D9DBE3 | #3A3935 |
| dialOuter | rgba(255,255,255,0.72) | #2A2927 |
| dialInner | #FFFFFF | #1F1E1D |
| dialLine | #E6E7EC | #3A3935 |
| dialPending | rgba(28,31,39,0.08) | rgba(255,255,255,0.09) |
| skeleton | rgba(28,31,39,0.07) | rgba(255,255,255,0.08) |
| pick | #1C1F27 | #33322F |
| onPick | #FFFFFF | #F5F4EF |
| pickSub | #B4B6C0 | #A6A39A |

## Type
| Token | Font | Size / line | Weight | Tracking |
|---|---|---|---|---|
| display | Geist | 40 / 44 | 600 | -3% |
| title-1 | Geist | 28 / 34 | 600 | -2% |
| title-2 | Geist | 20 / 26 | 600 | -1.5% |
| headline | Geist | 15 / 20 | 600 | -0.5% |
| body-strong | Geist | 14 / 20 | 500 | 0 |
| body | Geist | 14 / 20 | 400 | 0 |
| callout | Geist | 13 / 18 | 400 | 0 |
| caption | Geist | 12 / 16 | 400 | 0 |
| figure | Geist | 104 / 104 | 300 | -5% |
| data | Geist | 13 / 18 | 400 | 0, tabular figures |

## Spacing (4 px grid)
space-0.5 2 · space-1 4 · space-2 8 · space-3 12 · space-4 16 · space-5 20 · space-6 24 · space-8 32 · space-10 40 · space-12 48

## Radius
xs 6 (key hints) · sm 8 (small buttons) · md 10 (inner tiles) · lg 12 (controls, nav items, inputs) · xl 18 (cards) · 2xl 20 (panels) · pill 999 (status tags) · window 28

## Sizes
- Controls: lg 40 (radius 12), md 36 (radius 10), sm 28 (radius 8)
- Navigation item: 40 high, 12 radius, 12 inline padding, 12 gap icon to label
- Sidebar: 220 wide, 20 inline padding
- Top bar: 80 high
- Content: 48 inline padding, 32 top
- Card: radius 18, inset 8, inner tile 64 with radius 10
- Search: 40 high, 260 to 340 wide, key hint 22 high radius 6
- Window radius 28, 1 px line-strong border

## Motion
- Hover and press: 150 ms ease-out
- Panels and sheets: 220 ms ease-out

## Identity (v0.3)
Five colours. Accent is Lavender, Peach only as a quiet warm touch.

| Token | Value | Use |
|---|---|---|
| ink | #1C1F27 | Text, symbol, dark ground |
| lavender | #8C93F8 (dark mode #989EFA) | Accent, primary button, cleanable space |
| sky | #D1EBFA | Soft surfaces, gradient |
| frost | #FFFFFF | Window, cards |
| peach | #FFB087 | Warm touch, used sparingly |

Primary button: lavender background with ink text, in both modes.

### Signature gradient
Used in a few chosen places only: the Overview dial card, the Review, Cleaning and Done cards, onboarding and Settings. A base colour under three elliptical radial glows, each from its colour to transparent at 70%:
- Card (gradientBase #F9FAFC): sky #D1EBFA at 75% (42% by 62% at the left edge, halfway down), lavender #8C93F8 at 26% (36% by 52% at 96% across, top), peach #FFB087 at 20% (28% by 40%, bottom right).
- Window (gradientWindowBase #FBFBFD): sky at 80% (55% by 60% at the left edge, 40% down), lavender at 24% (50% by 55%, top right), peach at 18% (40% by 45%, bottom right).
- Dark mode has no gradient: the flat base colour (gradientBase #242321, gradientWindowBase #1F1E1D) with the gradientBorder line.

## Semantic colors
The colour meaning from design/README.md, the same everywhere.

| Token | Light | Dark | Use |
|---|---|---|---|
| used | #1C1F27 | #D9D7CF | Used space |
| cleanable | #8C93F8 | #989EFA | Cleanable space, main button |
| onCleanable | #1C1F27 | #1C1F27 | Text on cleanable |
| free | #BBDEF7 | #3B4349 | Free space in bars (on white) |
| freeOnGradient | #AAD3F4 | rgba(170,211,244,0.24) | Free space in bars (on the gradient card) |
| tagSafeBg | #D6ECFB | rgba(209,235,250,0.13) | Tag Safe background |
| tagSafeText | #1C1F27 | #D1EBFA | Tag Safe text |
| tagRebuildableBg | #E0E2FE | rgba(152,158,250,0.18) | Tag Rebuildable background |
| tagRebuildableText | #1C1F27 | #BEC1FC | Tag Rebuildable text |
| tagReviewBg | #FFD9C5 | rgba(255,144,91,0.17) | Tag Review first background |
| tagReviewText | #1C1F27 | #FFAA80 | Tag Review first text |
| tagInUseBg | #ECECF0 | rgba(255,255,255,0.07) | Tag In use background |
| tagInUseText | #71737D | #A6A39A | Not used for text: the In use tag text is text (tagInUseText is 4.0:1 on its fill in light) |
| peach | #FF905B | #FF905B | Strong peach accent, marks only (under 3:1 as text in light) |
| onPeach | #1C1F27 | #1C1F27 | Text on peach |
| categoryDeveloper | #007AFF | #0A84FF | Category icon: Developer |
| categoryDownloads | #5856D6 | #5E5CE6 | Category icon: Downloads |
| categoryApps | #32ADE6 | #64D2FF | Category icon: Apps |
| categoryAiTools | #AF52DE | #BF5AF2 | Category icon: AI tools |
| categoryLeftovers | #8E8E93 | #98989D | Category icon: Leftovers |
| categoryCreative | #FF9500 | #FF9F0A | Category icon: Creative |
| categoryBrowsers | #30B0C7 | #40C8E0 | Category icon: Browsers |
| categorySystem | #34C759 | #30D158 | Category icon: System |
| mapNeutral | #3A3D46 | #4A4946 | Map: System and macOS managed, Other, white text |
| mapDeveloper | #1485FF | #0A84FF | Map: Developer tools, ink text (4.57:1 light, 4.52:1 dark) |
| mapProjects | #30B0C7 | #40C8E0 | Map: Your projects |
| mapApps | #34C759 | #30D158 | Map: Apps |
| mapLibrary | #FF9500 | #FF9F0A | Map: Library and app data |
| mapDownloads | #FFCC00 | #FFD60A | Map: Downloads |
| mapFiles | #32ADE6 | #64D2FF | Map: Your files |
| mapCreative | #FF2D55 | #FF375F | Map: Creative tools |
| mapInk | #1C1F27 | #1C1F27 | Ink text on map tiles |
| success | #34C759 | #30D158 | "Your Mac is tidy" check |
