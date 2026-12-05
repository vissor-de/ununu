// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuScan

/// Space map (design/source/Map.html): the path row, the treemap of the level, and the detail panel of the selected
/// tile. Read-only: nothing can be removed here. Never starts a scan; it shows the last one.
struct SpaceMapScreen: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The tile growing to fill the map while drilling in.
    @State private var zoomingID: String?
    @State private var zoomed = false
    @State private var levelOpacity: Double = 1
    /// The tile the arrow keys are on. It is also the selected tile, so the detail panel follows the keyboard.
    @State private var focusedTileID: String?
    @FocusState private var mapFocused: Bool
    /// Bumped by every move between levels, so a zoom that finishes after the user went back does nothing.
    @State private var zoomToken = 0
    /// Escape, the mouse back button and the swipe.
    @State private var backGestures = BackGestureMonitor()

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader(title: "Space map")
            // Missing Full Disk Access is said by this notice only, so it is never shown twice.
            NoticeSlot(notice: model.notice(for: .spaceMap)) { model.perform($0) }
            if model.spaceMap.map == nil, case .noCache(let reason)? = model.scan.failure {
                MessageState(title: EdgeStates.scanFailedTitle, detail: reason) {
                    PrimaryButton(title: "Try again", height: 40, horizontalPadding: 22, fontSize: 14) { model.scan.rescan() }
                }
            } else {
                content
            }
        }
        .background {
            WindowAnchor { [backGestures] window in backGestures.attach(window) }
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        // VoiceOver's escape gesture goes one level up too.
        .accessibilityAction(.escape) { goBack() }
        .onAppear {
            model.spaceMap.refresh()
            backGestures.start(canGoBack: { [model] in !model.spaceMap.navigation.path.isEmpty }, goBack: { goBack() })
        }
        .onDisappear { backGestures.stop() }
        .onChange(of: model.scan.phase) { _, _ in model.spaceMap.refresh() }
        .onChange(of: model.scan.diskScan?.overview.scannedAt) { _, _ in model.spaceMap.refresh() }
    }

    private var content: some View {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    if let map = model.spaceMap.liveMap {
                        breadcrumb(map)
                        mapArea(map)
                    } else {
                        MapSkeleton()
                    }
                }
                .padding(.top, 28)
                .padding(.horizontal, 32)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(Palette.separator).frame(width: 1)
                Group {
                    if let map = model.spaceMap.liveMap, let tile = model.spaceMap.selected(map) {
                        MapDetailPanel(tile: tile, bars: model.spaceMap.bars(map, for: tile)) {
                            model.showCleanable(under: tile)
                        }
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 339)
            }
    }

    // MARK: Path row

    /// The volume, All folders and each level drilled into, then the legend. It always fits on one line: the legend
    /// goes first, then the levels between All folders and the last two are gathered in a "…" menu, then all but the
    /// volume and the current level. The volume never shrinks; a long current name shortens in the middle.
    private func breadcrumb(_ map: MapModel) -> some View {
        let crumbs = model.spaceMap.navigation.crumbList(map)
        let middle = MapNavigation.collapse(crumbs, keepFirst: 2, keepLast: 2)
        let tight = MapNavigation.collapse(crumbs, keepFirst: 1, keepLast: 1)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                crumbRow(crumbs, hidden: [], tail: [])
                Spacer(minLength: 12)
                legend
            }
            HStack(spacing: 8) {
                crumbRow(crumbs, hidden: [], tail: [])
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                crumbRow(middle.head, hidden: middle.hidden, tail: middle.tail)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                crumbRow(tight.head, hidden: tight.hidden, tail: tight.tail)
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder private func crumbRow(_ head: [MapNavigation.Crumb], hidden: [MapNavigation.Crumb],
                                       tail: [MapNavigation.Crumb]) -> some View {
        ForEach(Array(head.enumerated()), id: \.offset) { index, crumb in
            if index > 0 { chevron }
            crumbView(crumb, isVolume: index == 0)
        }
        if !hidden.isEmpty {
            chevron
            Menu {
                ForEach(Array(hidden.enumerated()), id: \.offset) { _, crumb in
                    Button(crumb.name) { goTo(depth: crumb.depth) }
                }
            } label: {
                Text("…")
                    .font(.geist(size: 14))
                    .foregroundStyle(Palette.secondary())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .pointingHandCursor()
            .accessibilityLabel("Folders in between")
        }
        ForEach(Array(tail.enumerated()), id: \.offset) { _, crumb in
            chevron
            crumbView(crumb, isVolume: false)
        }
    }

    private var chevron: some View {
        Icon(name: .chevronRight, size: 14).foregroundStyle(Palette.quietMark).accessibilityHidden(true)
    }

    /// The level shown now is plain text; every other part is a button to its level. The volume never shrinks.
    @ViewBuilder private func crumbView(_ crumb: MapNavigation.Crumb, isVolume: Bool) -> some View {
        if crumb.isCurrent {
            Text(crumb.name)
                .font(.geist(size: 14, weight: .medium))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .fixedSize(horizontal: isVolume, vertical: false)
                .layoutPriority(isVolume ? 2 : 1)
                .accessibilityAddTraits(.isHeader)
        } else {
            Button {
                goTo(depth: crumb.depth)
            } label: {
                Text(crumb.name)
                    .font(.geist(size: 14))
                    .foregroundStyle(Palette.secondary())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: isVolume, vertical: false)
            .layoutPriority(isVolume ? 2 : 0)
            .pointingHandCursor()
            .accessibilityLabel("Go to \(crumb.name)")
        }
    }

    private var legend: some View {
        HStack(spacing: 7) {
            // 16 × 10, radius 3, text2 and text3 stripes (Map.html variant bold).
            HatchFill(stripe: 3, strong: Palette.text2, soft: Palette.text3)
                .frame(width: 16, height: 10)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            Text("Cleanable part")
                .font(.geist(size: 13))
                .foregroundStyle(Palette.secondary())
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    // MARK: Map

    private func mapArea(_ map: MapModel) -> some View {
        let tiles = model.spaceMap.tiles(map)
        let levelID = model.spaceMap.navigation.path.last?.id ?? "top"
        return GeometryReader { geometry in
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let frames = MapModel.squarify(tiles.map { Double($0.bytes) }, in: bounds)
            ZStack(alignment: .topLeading) {
                ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                    let isZooming = zoomingID == tile.id && zoomed
                    let frame = isZooming ? bounds : frames[index]
                    let selected = model.spaceMap.navigation.selectionID == tile.id
                    // The keyboard position is the selection: the tile the arrows are on shows the selected border.
                    MapTileView(tile: tile, size: frame.size,
                                selected: (selected || (mapFocused && focusedTileID == tile.id)) && zoomingID == nil)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        .opacity(zoomingID != nil && zoomingID != tile.id && zoomed ? 0 : 1)
                        .zIndex(zoomingID == tile.id ? 1 : 0)
                        .onTapGesture {
                            focusedTileID = tile.id
                            click(tile, map)
                        }
                        .pointingHandCursor(tile.canDrill)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(AccessibilityText.mapTile(name: tile.name, bytes: tile.bytes,
                                                                      cleanableBytes: tile.cleanableBytes))
                        .accessibilityHint(AccessibilityText.mapTileHint(canDrill: tile.canDrill, selected: selected))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityAction { click(tile, map) }
                        .accessibilityActions {
                            if tile.canDrill {
                                Button("Open") { drill(into: tile, map) }
                            }
                        }
                }
            }
            .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
            .opacity(levelOpacity)
            .id(levelID)
            // The map takes the keyboard as one control: the arrows move to the nearest tile that way, Return or
            // Space opens it, Escape goes one level up (BackGestureMonitor). Tab moves on to the detail panel.
            .focusableContainer()
            .focused($mapFocused)
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                let direction: KeyboardFocus.Direction = switch press.key {
                case .upArrow: .up
                case .downArrow: .down
                case .leftArrow: .left
                default: .right
                }
                let current = focusedTileID.flatMap { id in tiles.contains { $0.id == id } ? id : nil }
                    ?? model.spaceMap.navigation.selectionID
                let entries = tiles.indices.map { (id: tiles[$0].id, frame: frames[$0]) }
                if let next = KeyboardFocus.nearest(from: current, direction, tiles: entries),
                   let tile = tiles.first(where: { $0.id == next }) {
                    focusedTileID = next
                    model.spaceMap.navigation.select(tile)
                }
                return .handled
            }
            .onKeyPress(keys: [.return, .space]) { _ in
                guard let id = focusedTileID ?? model.spaceMap.navigation.selectionID,
                      let tile = tiles.first(where: { $0.id == id }) else { return .ignored }
                if tile.canDrill {
                    drill(into: tile, map)
                } else {
                    model.spaceMap.navigation.select(tile)
                }
                return .handled
            }
            .onChange(of: mapFocused) { _, focused in
                guard focused, focusedTileID.map({ id in !tiles.contains { $0.id == id } }) ?? true else { return }
                focusedTileID = model.spaceMap.navigation.selectionID ?? tiles.first?.id
            }
            .onChange(of: levelID) { _, _ in focusedTileID = mapFocused ? model.spaceMap.navigation.selectionID ?? tiles.first?.id : nil }
        }
    }

    // MARK: Navigation

    private func click(_ tile: MapTile, _ map: MapModel) {
        guard zoomingID == nil else { return }
        if model.spaceMap.navigation.drillsOnClick(tile) {
            drill(into: tile, map)
        } else {
            model.spaceMap.navigation.select(tile)
        }
    }

    /// The tile grows to fill the map (0.25 s ease out), then the new tiles fade in. Reduce Motion: a 0.2 s cross fade.
    private func drill(into tile: MapTile, _ map: MapModel) {
        if reduceMotion {
            crossFade { model.spaceMap.navigation.drill(into: tile, map) }
            return
        }
        zoomingID = tile.id
        zoomToken &+= 1
        let token = zoomToken, generation = model.spaceMap.navigation.generation
        withAnimation(.easeOut(duration: 0.25)) {
            zoomed = true
        } completion: {
            // The level changed while it zoomed (back, the sidebar, a new map): stay where that left the user.
            guard token == zoomToken, model.spaceMap.navigation.generation == generation else {
                if token == zoomToken { zoomingID = nil; zoomed = false }
                return
            }
            levelOpacity = 0
            model.spaceMap.navigation.drill(into: tile, map)
            zoomingID = nil
            zoomed = false
            withAnimation(.easeOut(duration: 0.2)) { levelOpacity = 1 }
        }
    }

    private func goTo(depth: Int) {
        crossFade { model.spaceMap.navigation.pop(to: depth) }
    }

    private func goBack() {
        crossFade { model.spaceMap.navigation.back() }
    }

    private func crossFade(_ change: @escaping () -> Void) {
        // Any zoom still running is dropped.
        zoomToken &+= 1
        zoomingID = nil
        zoomed = false
        levelOpacity = 0
        change()
        withAnimation(.easeInOut(duration: 0.2)) { levelOpacity = 1 }
    }
}

/// No scan yet: placeholder tiles in the skeleton color, pulsing as Overview's placeholders do.
private struct MapSkeleton: View {
    var body: some View {
        GeometryReader { geometry in
            let frames = MapModel.squarify([30, 22, 16, 12, 10, 6], in: CGRect(origin: .zero, size: geometry.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(frames.enumerated()), id: \.offset) { _, frame in
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Palette.skeleton)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
        .pulse()
        .padding(.top, 36)
        .accessibilityHidden(true)
    }
}
