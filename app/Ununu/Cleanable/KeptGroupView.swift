// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// "Recently changed, kept for now" at the bottom of Cleanable: every item held back only because it changed within
/// the age limit. Collapsed by default; hidden when empty. Each row offers "Clean anyway", which moves the item into
/// its category, not ticked, until the next scan.
struct KeptGroupView: View {
    let group: KeptGroup
    @Binding var expanded: Bool
    let cleanAnyway: (CleanableItem) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Icon(name: expanded ? .chevronDown : .chevronRight, size: 17)
                        .foregroundStyle(Palette.secondary())
                    HStack(spacing: 0) {
                        Text(KeptGroup.title).oneLineLabel().font(.geist(size: 15, weight: .medium)).foregroundStyle(Palette.text)
                        Text("  " + group.summary).oneLineLabel().font(.geist(size: 15)).foregroundStyle(Palette.secondary())
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.accessibilityLabel)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityAddTraits(.isHeader)
            if expanded {
                ForEach(group.items) { item in
                    KeptRow(item: item) { cleanAnyway(item) }
                }
            }
        }
    }
}

/// One kept item, 64 high like a Cleanable row: the rule's tile, its name and short path, "Changed 3 days ago", the
/// size and "Clean anyway".
private struct KeptRow: View {
    let item: CleanableItem

    let action: () -> Void

    var body: some View {
        let path = CleanableList.subLine(item.paths, kinds: [item.matched.result.kind])
        HStack(spacing: 14) {
            IconTile(rule: item.rule.id, icon: item.category, size: 40, radius: 10, iconSize: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.geist(size: 14, weight: .medium))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Text(path)
                    .font(.geist(size: 12))
                    .foregroundStyle(Palette.secondary())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(CleanableList.tooltip(item.paths))
                Text(item.changedText(now: Date()))
                    .font(.geist(size: 12))
                    .foregroundStyle(Palette.secondary())
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SecondaryButton(title: "Clean anyway", height: 28, horizontalPadding: 12, fill: Palette.raised,
                            fontSize: 12, accessibilityLabel: "Clean anyway, \(item.name)") {
                action()
                Announce.post("\(item.name) added to cleanable items")
            }
            .fixedSize()
            SizeText(bytes: item.bytes)
                .frame(width: 72, alignment: .trailing)
        }
        .padding(.leading, 44)
        .padding(.trailing, 16)
        .frame(height: 64)
        .accessibilityElement(children: .contain)
    }
}
