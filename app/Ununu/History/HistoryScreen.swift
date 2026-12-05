// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuActions
import UnunuRules

/// History (design/source/History.html): the total freed and the runs on the left, the selected run's items on the
/// right, with Put back for items still in the Trash.
struct HistoryScreen: View {
    let model: AppModel
    private var history: HistoryController { model.history }

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader(title: "History")
            NoticeSlot(notice: history.notice, leading: 32, trailing: 40, top: 32) { model.perform($0) }
            if history.loaded && history.entries.isEmpty {
                Text(HistoryModel.emptyText)
                    .font(.geist(size: 14))
                    .foregroundStyle(Palette.secondary())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if history.loaded {
                HStack(spacing: 0) {
                    runsColumn
                        .frame(width: 399)
                    Rectangle().fill(Palette.separator).frame(width: 1)
                    ScrollView(.vertical) {
                        if let entry = history.selected {
                            RunDetail(entry: entry, history: history, categories: model.scan.ruleCategories)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await history.load() }
    }

    // MARK: Left column

    private var runsColumn: some View {
        let now = Date()
        let total = ByteSize(HistoryModel.totalFreed(history.entries))
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Freed in total")
                        .font(.geist(size: 14))
                        .foregroundStyle(Palette.secondary())
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(total.number)
                            .geist(size: 64, weight: .light, lineHeight: 64)
                            .tracking(-3.2)
                        Text(total.unit)
                            .font(.geist(size: 18, weight: .medium))
                    }
                    .foregroundStyle(Palette.text)
                    .accessibilityElement(children: .combine)
                    Text(HistoryModel.sinceText(history.entries, now: now))
                        .font(.geist(size: 14))
                        .foregroundStyle(Palette.secondary())
                }
                VStack(spacing: 4) {
                    ForEach(history.entries) { entry in
                        RunRow(entry: entry, selected: entry.id == history.selected?.id, now: now) {
                            history.select(entry.id)
                        }
                    }
                }
            }
            .padding(.top, 32)
            .padding(.leading, 32)
            .padding(.trailing, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One run: 68 high, radius 14, padding 0 16, the date and item lines, the gain on the right.
private struct RunRow: View {
    let entry: HistoryEntry
    let selected: Bool
    let now: Date
    let action: () -> Void

    var body: some View {
        let gain = ByteSize(HistoryModel.gain(entry))
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(HistoryModel.dateLine(entry.startedAt, now: now))
                        .lineLimit(1)
                        .font(.geist(size: 14, weight: .medium))
                        .foregroundStyle(Palette.text)
                    Text(HistoryModel.runSubLine(entry))
                        .lineLimit(1)
                        .font(.geist(size: 13))
                        .foregroundStyle(Palette.secondary(on: selected ? .selectedRow : .window))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(gain.number)
                        .oneLineLabel()
                        .font(.geist(size: 24, weight: .light))
                        .tracking(-0.72)
                    Text(gain.unit)
                        .oneLineLabel()
                        .font(.geist(size: 13, weight: .medium))
                }
                .foregroundStyle(Palette.text)
            }
            .padding(.horizontal, 16)
            .frame(height: 68)
            .background(selected ? Palette.selected : Color.clear,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The right column: title, the measured line and explanations, then one row per rule.
private struct RunDetail: View {
    let entry: HistoryEntry
    let history: HistoryController
    let categories: [String: RuleCategory]

    var body: some View {
        let now = Date()
        let rows = HistoryModel.rows(entry, categories: categories)
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                (Text(HistoryModel.dateLine(entry.startedAt, now: now) + " ")
                    + Text(SizeLabels.freed(HistoryModel.gain(entry))).foregroundStyle(Palette.secondary()))
                    .font(.geist(size: 20, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(Palette.text)
                VStack(alignment: .leading, spacing: 2) {
                    Text(HistoryModel.measuredLine(entry))
                    ForEach(Array(entry.explanations.enumerated()), id: \.offset) { _, explanation in
                        Text(explanation.plainText)
                    }
                }
                .font(.geist(size: 14))
                .foregroundStyle(Palette.secondary())
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    HistoryItemRowView(row: row, first: index == 0, now: now,
                                       busy: history.puttingBack.contains(row.id),
                                       errors: history.errors[row.id] ?? []) {
                        Task { await history.putBack(row, in: entry) }
                    }
                }
            }
        }
        .padding(.top, 32)
        .padding(.horizontal, 40)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One aggregated item row: 72 high, a line above every row but the first.
private struct HistoryItemRowView: View {
    let row: HistoryItemRow
    let first: Bool
    let now: Date
    let busy: Bool
    let errors: [String]
    let putBack: () -> Void

    var body: some View {
        let size = ByteSize(row.bytes)
        let main = row.notCleaned ? Palette.text2 : Palette.text
        VStack(alignment: .leading, spacing: 0) {
            if !first { Rectangle().fill(Palette.separator).frame(height: 1) }
            HStack(spacing: 14) {
                tile
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(.geist(size: 14, weight: .medium))
                        .foregroundStyle(main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(HistoryModel.subLine(row.state, now: now))
                        .font(.geist(size: 13))
                        .foregroundStyle(Palette.secondary())
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if row.canPutBack {
                    SecondaryButton(title: "Put back", height: 32, horizontalPadding: 14, fill: Palette.raised, action: putBack)
                        .disabled(busy)
                        .fixedSize()
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(size.number)
                        .font(.geist(size: 22, weight: .light))
                        .tracking(-0.66)
                    Text(size.unit)
                        .font(.geist(size: 13, weight: .medium))
                }
                .foregroundStyle(main)
                .frame(width: 96, alignment: .trailing)
            }
            .frame(height: 72)
            ForEach(Array(errors.enumerated()), id: \.offset) { _, message in
                Text(message)
                    .font(.geist(size: 13))
                    .foregroundStyle(Palette.errorText)
                    .padding(.leading, 54)
                    .padding(.bottom, 8)
            }
        }
        // One element with a summary; Put back and any error stay inside it.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AccessibilityText.historyItem(name: row.name, bytes: row.bytes))
        .accessibilityValue(HistoryModel.subLine(row.state, now: now))
        .onChange(of: errors) { old, new in
            guard old.isEmpty, let reason = new.first else { return }
            Announce.post(AccessibilityText.putBackFailed(name: row.name, reason: reason))
        }
    }

    /// Rule items: the item tile (app icon, brand mark or category icon). Large files keep their type icon.
    @ViewBuilder private var tile: some View {
        switch row.icon {
        case .category(let category):
            IconTile(rule: row.ruleId, icon: category, size: 40, radius: 10, iconSize: 20)
        case .largeFile(let icon):
            plainTile(icon)
        case .unknown:
            plainTile(.file)
        }
    }

    private func plainTile(_ name: IconName) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Icon(name: name, size: 20)
            .foregroundStyle(Palette.secondary())
            .frame(width: 40, height: 40)
            .background(Palette.raised, in: shape)
            .overlay(shape.strokeBorder(Palette.separator, lineWidth: 1))
    }
}
