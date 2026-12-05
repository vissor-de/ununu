# Ununu design hand-off

This folder is the source of truth for the app UI. Every screen matches these designs, in light and dark.

## Files

- `screens/` rendered screens at 2x, 1440 × 860 canvas with the 1360 × 780 window inside it. Light is `<Screen>.png`, dark is `<Screen>-dark.png`.
- `source/` the HTML each screen was drawn from. Overview.html holds all three Overview states (prop state: done, scanning, finding). Read exact values (sizes, spacing, radii, colors, font weights) from these files instead of measuring the pictures. The JavaScript at the bottom of each file holds the light and dark color sets and the sample data.
- `tokens.md` and `tokens.json` in the parent folder: the global design tokens.

## Screens

| Screen | Light | Dark |
|---|---|---|
| Welcome | screens/Welcome.png | screens/Welcome-dark.png |
| Full Disk Access | screens/Access.png | screens/Access-dark.png |
| Overview (done) | screens/Overview.png | screens/Overview-dark.png |
| Overview while scanning the disk | screens/OverviewScanning.png | screens/OverviewScanning-dark.png |
| Overview while finding cleanable items | screens/OverviewFinding.png | screens/OverviewFinding-dark.png |
| Cleanable with item detail | screens/Cleanable.png | screens/Cleanable-dark.png |
| Review and clean | screens/Review.png | screens/Review-dark.png |
| Cleaning (progress) | screens/Progress.png | screens/Progress-dark.png |
| Done | screens/Done.png | screens/Done-dark.png |
| Space map | screens/Map.png | screens/Map-dark.png |
| Space map in colour (the approved look, replaces the grey tiles) | screens/MapColour.png | screens/MapColour-dark.png |
| Overview, nothing to clean | screens/OverviewTidy.png | screens/OverviewTidy-dark.png |
| Large files | screens/Large.png | screens/Large-dark.png |
| History | screens/History.png | screens/History-dark.png |
| Settings | screens/Settings.png | screens/Settings-dark.png |
| Foundation (all tokens on one board) | screens/Foundation.png | screens/Foundation-dark.png |
| Identity (gradient and palette) | screens/Identity.png | |
| Symbol | screens/Main.png | |

The sample numbers and names in the screens are placeholders for layout. The app shows real scan data.

## Color meaning (the same everywhere)

| Meaning | Light | Dark |
|---|---|---|
| Used space | ink #1C1F27 | #D9D7CF |
| Cleanable space, main button | lavender #8C93F8, text ink | #989EFA, text ink |
| Free space in bars (on white) | sky #BBDEF7 | #3B4349 |
| Free space in bars (on the gradient card) | sky #AAD3F4 | rgba(170,211,244,0.24) |
| Tag Safe | background #D6ECFB, text ink | background rgba(209,235,250,0.13), text #D1EBFA |
| Tag Rebuildable | background #E0E2FE, text ink | background rgba(152,158,250,0.18), text #BEC1FC |
| Tag Review first, anything that needs the user | background #FFD9C5, text ink | background rgba(255,144,91,0.17), text #FFAA80 |
| Tag In use | background #ECECF0, text #71737D | background rgba(255,255,255,0.07), text #A6A39A |
| Tag Kept (same as In use) | background #ECECF0, text #71737D | background rgba(255,255,255,0.07), text #A6A39A |
| Strong peach accent (second tone) | #FF905B, text ink | #FF905B, text ink |

## Neutrals

| Token | Light | Dark (warm charcoal, no blue cast) |
|---|---|---|
| canvas | #EFEFF2 | #141413 |
| window | #FFFFFF | #1F1E1D |
| sidebar | #F7F7F9 | #1A1918 |
| surface | #F7F8FB | #262624 |
| raised | #FFFFFF | #2B2A27 |
| selected | rgba(28,31,39,0.06) | rgba(255,255,255,0.07) |
| line | #ECECF0 | #2E2D2A |
| line strong | #E2E3E8 | #3A3935 |
| text | #1C1F27 | #F5F4EF |
| text 2 | #71737D | #A6A39A |
| text 3 | #A2A4AD | #6E6C66 |
| gradient card base | #F9FAFC (with the signature gradient) | #242321 flat, no gradient |
| gradient card border | #EAEBFB | #2E2D2A |

## Dark mode surfaces

Dark mode never uses the signature gradient. Cards that carry the gradient in light (Overview dial card, Review, Cleaning, Done) are flat #242321 with a 1 px #2E2D2A border in dark. The onboarding window is flat #1F1E1D in dark. Light keeps the gradient.

## Sizes on screen

- Never more than 4 digits in a size. The unit changes with the number.
- Under 1 MB: KB, no decimal (820 KB). Under 1 GB: MB, no decimal (640 MB). Under 1,000 GB: GB, one decimal (42.6 GB, 999.9 GB). From 1,000 GB: TB, one decimal (1.2 TB, 12.4 TB).
- 1 KB = 1,000 bytes, 1 GB = 1,000,000,000 bytes, like Finder.
- The dial number and its unit use this rule too; the unit sits raised beside the number.
- A size that can be cleaned is text (decimal part text2). A Cleanable row with nothing to clean (In use or Kept) shows its real size on disk, all in text2, never "0 KB". Totals (group headers, the Cleanable header, the bottom bar, the Overview dial) count only what can be cleaned; a group header with nothing to clean shows its name alone.

## The Overview dial

- 81 ticks on a 270 degree arc (from minus 135 to plus 135 degrees), each 4 × 22, radius 2, on a radius of 220 around the dial center. Tick colors: used, cleanable (lavender), free (sky), or pending.
- Inside: a dashed guide ring (diameter 360), an outer disc (diameter 316) and an inner disc (diameter 260), flat fills with 1 px borders, no shadows. Values in Overview.html.
- The number sits centered in the inner disc (Geist Light 76, unit Medium 16 raised), the subtitle under it.
- A small lavender dot on the outer disc marks where cleanable ends (done state only).
- "Empty" and "Full" sit under the two arc ends with clear space.

## Motion

- Scanning: ticks turn from pending to used from left to right as the scan reads the disk (scanned bytes / used bytes). The two to three ticks at the front are lavender, fading backwards. The number counts the GB scanned so far. Category rows are quiet placeholders that pulse gently (opacity 0.5 to 1, 1.2 s, ease in out), fading out downwards.
- Finding: used ticks are solid; the cleanable part fills in lavender as rules finish, the not-yet-found part shows lavender at 32 percent. The number counts up the GB found so far. Each category row replaces a placeholder with a fade and 8 pt rise (0.3 s), one after another.
- Done: the number counts up to its final value (0.6 s ease out), the largest category row fills ink, the legend and the Review and clean button fade in (0.3 s).
- Tick color changes fade over 0.25 s. Numbers count with an ease out curve, never jumping.
- Reduce Motion: no sweep, no pulse, no count up; states cross fade in 0.2 s.

## Contrast

- Body text needs 4.5:1 against its real background (alpha composited), large text (24 pt and up, or 19 pt bold) 3:1. Disabled controls are exempt.
- text3 is only for non-text elements: icon strokes, lines, tick marks, disabled controls, placeholder text in empty fields. Real text never uses it.
- Secondary text is text2 where text2 reaches 4.5:1 and text where it does not: in light, on the sidebar, surface, selected rows and both signature gradients (`Palette.secondary(on:)`).
- Error text is text; peach stays for marks. The In use and Kept tag text is text.
- Map tile sizes and names are ink at full strength on every colour fill and white on the neutral fill. Ink on the Developer tools blue is 4.57:1 in light (#1485FF) and 4.52:1 in dark (#0A84FF).
- Quiet marks in text3 are only the map path chevrons, the step row chevron and the empty not-started step circle. The remove x in Settings › Never touch is the only visible part of its button, so it is text2 (4.57:1 in light, 3.70:1 at the window gradient glow, 6.60:1 in dark).
- Increase Contrast: secondary text uses text, quiet marks text2, the remove x text, lines lineStrong.
- Every pair is listed in app/Ununu/Design/ContrastPairs.swift and checked against tokens.json by ContrastTests.

## Space map colours

Map.html with variant "bold" is the approved look. Area colours (light / dark), never purple or indigo, since lavender means cleanable:
- System and macOS managed: neutral #3A3D46 / #4A4946, white text
- Developer tools: blue #1485FF / #0A84FF, ink text (4.57:1 in light, 4.52:1 in dark)
- Your projects: teal #30B0C7 / #40C8E0, ink text
- Apps: green #34C759 / #30D158, ink text
- Library and app data: orange #FF9500 / #FF9F0A, ink text
- Downloads: yellow #FFCC00 / #FFD60A, ink text
- Your files: cyan #32ADE6 / #64D2FF, ink text
- Creative tools: pink #FF2D55 / #FF375F, ink text
- Other users, Trash, Snapshots, Other: neutral as macOS managed
- Free: transparent with a dashed line
The cleanable part is a band at the top of the tile, inset 6, radius 8, height = cleanable share of the tile (minimum 34), filled with white hatching (135 degrees, 5 px stripes of white 34% and 12%). The pill sits inside it, inset 6, white with ink text. Selected tile, and the tile the arrow keys are on: a 1.5 pt inner border in the tile's text colour at 50% (see Focus and selection). Detail panel bars use the area colour, lavender for cleanable children.

## Focus and selection

- Containers never show a focus ring: no list, grid or map gets the blue system ring, by click or by keyboard.
- Only standard controls (buttons, text fields, toggles, pickers) show the native macOS ring, and only when the user moves with Tab.
- The keyboard position is the selection: the row or tile the arrow keys are on shows the normal selected fill or border, as in Finder.
- The selection border (SelectionStyle, one source for tiles and rows): 1.5 pt inside the item's own rounded rectangle, same corner radius, no gap and no offset, in the text colour on it at 50%; with Increase Contrast on, 2 pt at 100%. Nothing changes size or moves.
  - Space map: the selected tile, in its text colour (ink on ink-text tiles, white on white-text tiles).
  - Cleanable and Large files: the selected row keeps the selected fill and adds the border in text at 50%. Text at 50% reaches 3:1 over the window and over the selected fill in both modes (ContrastPairs, non-text).

## Nothing to clean

Overview when nothing is cleanable: a 56 green circle (#34C759 / #30D158) with a white check (stroke 2.4) in the dial, "Your Mac is tidy" (22 Medium), "<free> free on your disk" (14 text2). Ticks show used and free only. Category rows show a 20 green circle with a white check in place of the size. Legend: Used and Free. Under it: "Nothing to clean right now. Ununu checks again on every scan." in 13 secondary text (text2, or text where text2 falls under 4.5:1).

Cleanable when every row is In use or Kept (and the kept-for-now group keeps the list on screen): the header reads "Nothing to clean right now"; the bottom bar hides the selected count, Select all and Deselect all, shows "Nothing to clean right now" in 14 text2 where the total was, and keeps Review and clean disabled. The detail panel keeps the size on disk large in text2 with "In use, nothing to clean here" or "Kept, nothing to clean here" under it in 14 text2, and hides Clean only this. An item that can be cleaned only in part shows "Up to <size> can be cleaned" there instead.

## Rules that always apply

- Font: Geist only (Regular, Medium, SemiBold, Light for big numbers), tabular figures. Never Geist Mono.
- Icons: Tabler, stroke 1.5 to 1.75. App icons for items are the real macOS app icons where the app is installed.
- Big GB numbers are Geist Light with a smaller unit beside them.
- Native macOS window: edge-to-edge sidebar with traffic lights, uniform toolbar, the symbol in the sidebar on the left. Never the word "Ununu" next to the symbol.
- No drop shadows. No colored stripe on the left edge of cards or banners, and no colored line under tiles. No all-caps labels with wide letter spacing. No em dashes in any text.
- No divider line under the last row of a bordered list.
- A box inside a card keeps the same distance on every edge it hugs, and its corner radius is the outer radius minus that distance.
- Nothing scrolls inside a clipped box. Long content scrolls with the whole main area.
- Every screen in light and dark, following the system appearance.
