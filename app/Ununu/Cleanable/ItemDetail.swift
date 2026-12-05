// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI
import UnunuActions
import UnunuSafety

/// The item detail panel, 380 wide (Cleanable.html), for one rule row: tile, name, sub line, the size large, then
/// What it is, After cleaning, How it is removed, In use or Kept (when nothing can be cleaned) and, for more than one
/// match, Folders with a checkbox per match. Show in Finder, Clean only this (hidden when nothing can be cleaned) and,
/// for an open app, Quit at the bottom. The whole panel
/// scrolls when it is taller than the window.
struct ItemDetail: View {
    let model: AppModel
    let row: RuleRow?

    private static let resolver = ToolResolver()

    var body: some View {
        GeometryReader { viewport in
            ScrollView(.vertical) {
                if let row {
                    content(row)
                        .padding(.top, 32)
                        .padding(.horizontal, 32)
                        .padding(.bottom, 28)
                        .frame(minHeight: viewport.size.height, alignment: .top)
                        .id(row.id)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func content(_ row: RuleRow) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 18) {
                IconTile(rule: row.id, icon: row.category, size: 56, radius: 14, iconSize: 28)
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.name)
                        .font(.geist(size: 20, weight: .semibold))
                        .tracking(-0.3)
                        .foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(row.subLine())
                        .font(.geist(size: 14))
                        .foregroundStyle(Palette.secondary())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(CleanableList.tooltip(row.paths))
                }
                // The size on disk, quiet when nothing can be cleaned; under it, what can be cleaned when that is
                // less, or why nothing can.
                VStack(alignment: .leading, spacing: 4) {
                    LargeSize(bytes: row.diskBytes, color: row.isDisabled ? Palette.text2 : Palette.text)
                    if let line = row.detailLine {
                        Text(line)
                            .font(.geist(size: 14))
                            .foregroundStyle(Palette.secondary())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            VStack(alignment: .leading, spacing: 20) {
                section("What it is") { body(row.rule.explain) }
                section("After cleaning") { body(row.rule.after) }
                section("How it is removed") {
                    body(CleanableList.removalSentence(for: row.rule) { Self.resolver.resolve($0) != nil })
                }
                if let hold = row.hold {
                    section(hold.tag.rawValue) { body(Self.reasons(row).joined(separator: "\n")) }
                }
                if row.matches.count > 1 {
                    section("Folders") {
                        VStack(spacing: 0) {
                            ForEach(row.matches) { item in
                                FolderLine(item: item, checked: model.cleanableSelection.contains(item.id)) {
                                    model.toggleSelection(item)
                                }
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            // Show in Finder and Clean only this; Quit joins them, on a second line when the panel is too narrow.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { actions(row, includeQuit: true) }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) { actions(row, includeQuit: false) }
                    quitButton(row)
                }
            }
        }
    }

    @ViewBuilder private func actions(_ row: RuleRow, includeQuit: Bool) -> some View {
        SecondaryButton(title: "Show in Finder", fill: Palette.raised) {
            let url = URL(fileURLWithPath: CleanableList.revealPath(row.paths))
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        // Hidden when nothing in the item can be cleaned.
        if !row.isDisabled {
            SecondaryButton(title: "Clean only this", fill: Palette.raised) {
                model.cleanOnly(row)
            }
        }
        if includeQuit { quitButton(row) }
    }

    @ViewBuilder private func quitButton(_ row: RuleRow) -> some View {
        if let app = runningApp(row) {
            SecondaryButton(title: "Quit \(app)", fill: Palette.raised) {
                Task { await model.quitApp(named: app, for: row) }
            }
        }
    }

    /// Every distinct reason of the row's matches, in order.
    static func reasons(_ row: RuleRow) -> [String] {
        var seen = Set<String>()
        return row.matches.flatMap(\.inUseReasons).map(\.plainText).filter { seen.insert($0).inserted }
    }

    /// The first "<app> is open" reason of any match whose app is running now.
    private func runningApp(_ row: RuleRow) -> String? {
        for case .appRunning(let name) in row.matches.flatMap(\.inUseReasons)
        where !AppModel.runningApps(named: name, bundleIds: row.rule.inUse.bundleIds).isEmpty {
            return name
        }
        return nil
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.geist(size: 13, weight: .medium))
                .foregroundStyle(Palette.text)
            content()
        }
    }

    private func body(_ text: String) -> some View {
        Text(text)
            .geist(size: 14, lineHeight: 21)
            .foregroundStyle(Palette.secondary())
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One match in Folders: checkbox, shortened path (13, middle truncation, full path on hover), size in text2.
/// 36 high; an in-use match is 52 high with its first reason under the path, the text in text2, the checkbox off.
private struct FolderLine: View {
    let item: CleanableItem
    let checked: Bool
    let toggle: () -> Void

    var body: some View {
        let reason = item.inUseReasons.first?.plainText
        HStack(spacing: 10) {
            Checkbox(state: checked && item.isSelectable ? .checked : .empty, enabled: item.isSelectable,
                     label: PathDisplay.abbreviated(item.matched.result.path), toggle: toggle)
            VStack(alignment: .leading, spacing: 2) {
                Text(PathDisplay.abbreviated(item.matched.result.path))
                    .font(.geist(size: 13))
                    .foregroundStyle(item.isInUse ? Palette.text2 : Palette.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.matched.result.path)
                if let reason {
                    Text(reason)
                        .font(.geist(size: 12))
                        .foregroundStyle(Palette.secondary())
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(ByteSize(item.bytes).text)
                .font(.geist(size: 13))
                .foregroundStyle(Palette.secondary())
                .lineLimit(1)
                .fixedSize()
        }
        .frame(height: reason == nil ? 36 : 52)
    }
}

/// Geist Light 56 (line height 56, −0.05em) with the unit in Medium 16 at its foot, 6 apart.
private struct LargeSize: View {
    let bytes: Int64
    var color: Color = Palette.text

    var body: some View {
        let size = ByteSize(bytes)
        HStack(alignment: .bottom, spacing: 6) {
            Text(size.number)
                .tracking(-2.8)
                .geist(size: 56, weight: .light, lineHeight: 56)
            Text(size.unit)
                .font(.geist(size: 16, weight: .medium))
                .padding(.bottom, 8)
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }
}
