// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI
import UnunuActions
import UnunuRules

/// Cleanable (design/source/Cleanable.html): header with the item count and By category / By size, the list with
/// its fixed bottom bar, and the item detail on the right. Reads the last scan; never starts one on its own.
struct CleanableScreen: View {
    let model: AppModel
    @FocusState private var listFocused: Bool
    /// The kept group starts collapsed.
    @State private var keptExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var scan: ScanController { model.scan }

    var body: some View {
        let items = model.cleanableRows
        VStack(spacing: 0) {
            SectionHeader(title: "Cleanable", status: status(items)) {
                SegmentedControl(selection: Binding(get: { model.cleanableOrder }, set: { model.cleanableOrder = $0 }),
                                 options: [(.byCategory, "By category"), (.bySize, "By size")])
            }
            NoticeSlot(notice: model.notice(for: .cleanable)) { model.perform($0) }
            if scan.isRunning || scan.phase == .idle {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        loadingList
                        bottomBar(items: [])
                    }
                    .frame(minWidth: 480, maxWidth: .infinity)
                    detailDivider
                    Color.clear.frame(width: 379)
                }
            } else if case .noCache(let reason)? = scan.failure {
                MessageState(title: EdgeStates.scanFailedTitle, detail: reason) {
                    PrimaryButton(title: "Try again", height: 40, horizontalPadding: 22, fontSize: 14) { scan.rescan() }
                }
            } else if scan.rulesFailed {
                MessageState(title: EdgeStates.rulesFailedTitle, detail: EdgeStates.rulesFailedLine) {
                    SecondaryButton(title: "Try again", height: 32, horizontalPadding: 14, fill: Palette.raised) {
                        scan.retryRules()
                    }
                }
            } else if EdgeStates.cleanableIsEmpty(items) && model.keptGroup.items.isEmpty {
                nothingToClean(EdgeStates.inUseRows(items))
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        list(items)
                        bottomBar(items: items)
                    }
                    .frame(minWidth: 480, maxWidth: .infinity)
                    detailDivider
                    ItemDetail(model: model, row: focusedItem(items))
                        .frame(width: 379)
                }
            }
        }
    }

    private var detailDivider: some View {
        Rectangle().fill(Palette.separator).frame(width: 1)
    }

    private func status(_ items: [RuleRow]) -> String? {
        if scan.failure.map({ if case .noCache = $0 { true } else { false } }) == true || scan.rulesFailed { return nil }
        if scan.isRunning || scan.phase == .idle {
            return OverviewStatus.text(isScanning: scan.isScanningDisk || scan.phase == .idle, filesScanned: scan.filesScanned,
                                       isMatching: scan.isMatching, lastScan: nil, now: Date())
        }
        return CleanableList.header(items)
    }

    // MARK: List

    /// Rows in the order shown, for focus movement.
    private func ordered(_ items: [RuleRow]) -> [RuleRow] {
        switch model.cleanableOrder {
        case .byCategory: CleanableList.groups(items).flatMap(\.rows)
        case .bySize: CleanableList.bySize(items)
        }
    }

    private func focusedItem(_ items: [RuleRow]) -> RuleRow? {
        let rows = ordered(items)
        return rows.first { $0.id == model.focusedRowID } ?? rows.first
    }

    private func list(_ items: [RuleRow]) -> some View {
        let focusedID = focusedItem(items)?.id
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 28) {
                    switch model.cleanableOrder {
                    case .byCategory:
                        ForEach(CleanableList.groups(items)) { group in
                            VStack(alignment: .leading, spacing: 6) {
                                GroupHeader(group: group)
                                ForEach(group.rows) { row($0, focusedID: focusedID) }
                            }
                            .id(group.category)
                        }
                    case .bySize:
                        VStack(spacing: 6) {
                            ForEach(CleanableList.bySize(items)) { row($0, focusedID: focusedID) }
                        }
                    }
                    let kept = model.keptGroup
                    if !kept.items.isEmpty {
                        KeptGroupView(group: kept, expanded: $keptExpanded) { model.cleanAnyway($0) }
                    }
                }
                .padding(.top, 28)
                .padding(.horizontal, 32)
                .padding(.bottom, 28)
            }
            .focusableContainer()
            .focused($listFocused)
            // The list never shows a focus ring; the selected fill shows the row the keyboard is on.
            .onKeyPress(.upArrow) { moveFocus(-1, items, proxy); return .handled }
            .onKeyPress(.downArrow) { moveFocus(1, items, proxy); return .handled }
            .onKeyPress(.space) {
                if let row = focusedItem(items), !row.isDisabled {
                    model.toggleRow(row)
                }
                return .handled
            }
            .onAppear {
                listFocused = true
                scrollToCategory(proxy)
            }
            .onChange(of: model.selectedCategory) { _, _ in scrollToCategory(proxy) }
        }
    }

    private func row(_ row: RuleRow, focusedID: String?) -> some View {
        CleanableRow(row: row, state: row.checkState(model.cleanableSelection), focused: row.id == focusedID,
                     focus: {
                         model.focusedRowID = row.id
                         listFocused = true
                     },
                     toggle: { model.toggleRow(row) },
                     keepForNow: row.includedItemID == nil ? nil : { model.keepForNow(row) })
            .id(row.id)
    }

    private func moveFocus(_ step: Int, _ items: [RuleRow], _ proxy: ScrollViewProxy) {
        let rows = ordered(items)
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == model.focusedRowID } ?? 0
        let next = rows[min(rows.count - 1, max(0, current + step))]
        model.focusedRowID = next.id
        proxy.scrollTo(next.id)
    }

    /// Opened from an Overview category: scroll to its group once.
    private func scrollToCategory(_ proxy: ScrollViewProxy) {
        guard let category = model.selectedCategory else { return }
        model.cleanableOrder = .byCategory
        DispatchQueue.main.async {
            proxy.scrollTo(category, anchor: .top)
            // From the Space map: the rule it asked for, when Cleanable lists it.
            let asked = model.focusAfterScroll.flatMap { id in model.cleanableRows.first { $0.id == id }?.id }
            model.focusAfterScroll = nil
            model.focusedRowID = asked
                ?? CleanableList.groups(model.cleanableRows).first { $0.category == category }?.rows.first?.id
            model.selectedCategory = nil
        }
    }

    private var loadingList: some View {
        ScrollView(.vertical) {
            VStack(spacing: 10) {
                ForEach(0..<CategoryList.barWidths.count, id: \.self) { slot in
                    PlaceholderRow(barWidth: CategoryList.barWidths[slot], opacity: CategoryList.scanningOpacities[slot])
                }
            }
            .padding(.top, 28)
            .padding(.horizontal, 32)
        }
        .scrollDisabled(true)
    }

    // MARK: Bottom bar

    /// 72 high with a top line: "<rows> of <rows> selected" (rows with something to clean), Select all and Deselect
    /// all, the selected total, Review and clean. With nothing to clean: "Nothing to clean right now" in text2 where
    /// the total was, and Review and clean disabled.
    ///
    /// Nothing in it ever wraps. When the column is narrow, the hint goes first, then Select all and Deselect all
    /// move into a menu on the count; the count, the total and Review and clean always show in full. At the smallest
    /// window (1100 wide: a 500 pt column next to the 379 pt detail panel) the compact form is the one shown.
    private func bottomBar(items: [RuleRow]) -> some View {
        let selection = model.cleanableSelection
        let cleanable = CleanableList.cleanableRows(items)
        // A mixed row counts as selected; in-use and kept matches never count towards the total.
        let selected = cleanable.filter { $0.checkState(selection) != .empty }
        let bytes = cleanable.reduce(Int64(0)) { $0 + $1.selectedBytes(selection) }
        let matches = cleanable.flatMap(\.matches)
        let bar = FooterState(
            count: "\(selected.count) of \(cleanable.count) selected",
            canSelectAll: CleanableList.canSelectAll(matches, selection),
            canDeselectAll: CleanableList.canDeselectAll(matches, selection),
            showsHint: CleanableList.hasReviewRows(items),
            nothing: cleanable.isEmpty && !scan.isRunning && scan.phase != .idle,
            bytes: bytes,
            canReview: !selected.isEmpty)
        return ViewThatFits(in: .horizontal) {
            footer(bar, select: .buttons, hint: bar.showsHint)
            footer(bar, select: .buttons, hint: false)
            footer(bar, select: .menu, hint: false)
            footer(bar, select: .menu, hint: false, tight: true)
        }
        .frame(height: 71)
        .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: 1).offset(y: -1) }
        .padding(.top, 1)
    }

    private struct FooterState {
        var count: String
        var canSelectAll: Bool
        var canDeselectAll: Bool
        var showsHint: Bool
        var nothing: Bool
        var bytes: Int64
        var canReview: Bool
    }

    private enum SelectForm { case buttons, menu }

    /// One layout of the bottom bar. `tight` is the last resort: less padding and spacing, never smaller text.
    private func footer(_ bar: FooterState, select: SelectForm, hint: Bool, tight: Bool = false) -> some View {
        HStack(spacing: tight ? 8 : 12) {
            if !bar.nothing {
                switch select {
                case .buttons:
                    countText(bar.count)
                    HStack(spacing: 16) {
                        TextButton(title: "Select all", fontSize: 14) { model.selectAll() }
                            .disabled(!bar.canSelectAll)
                        TextButton(title: "Deselect all", fontSize: 14) { model.deselectAll() }
                            .disabled(!bar.canDeselectAll)
                    }
                case .menu:
                    selectMenu(bar)
                }
            }
            if hint {
                Text("Review first items are ticked one by one")
                    .font(.geist(size: 13))
                    .foregroundStyle(Palette.secondary())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            Spacer(minLength: 0)
            if bar.nothing {
                Text(EdgeStates.nothingToCleanNow)
                    .font(.geist(size: 14))
                    .foregroundStyle(Palette.secondary())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Text(SizeLabels.selectedTotal(bar.bytes))
                    .font(.geist(size: 20))
                    .tracking(-0.4)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .numericTransition(reduceMotion)
            }
            PrimaryButton(title: "Review and clean", height: 40, horizontalPadding: tight ? 18 : 22, fontSize: 14) {
                model.startReview()
            }
            .disabled(!bar.canReview)
        }
        .padding(.leading, tight ? 24 : 32)
        .padding(.trailing, 24)
    }

    private func countText(_ count: String) -> some View {
        Text(count)
            .font(.geist(size: 14))
            .foregroundStyle(Palette.secondary())
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    /// The compact form of Select all and Deselect all: the count opens a menu with both.
    private func selectMenu(_ bar: FooterState) -> some View {
        Menu {
            Button("Select all") { model.selectAll() }
                .disabled(!bar.canSelectAll)
            Button("Deselect all") { model.deselectAll() }
                .disabled(!bar.canDeselectAll)
        } label: {
            HStack(spacing: 4) {
                countText(bar.count)
                Icon(name: .chevronDown, size: 12)
                    .foregroundStyle(Palette.secondary())
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PressFeedback())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(bar.count)
        .accessibilityHint("Select all or deselect all")
    }

    // MARK: Nothing to clean

    /// "Your Mac is tidy" (the green check, the free space and Rescan), with the rows that are fully in use above it
    /// under "In use right now", so the user sees why.
    private func nothingToClean(_ inUse: [RuleRow]) -> some View {
        let free = model.overviewMetrics?.freeBytes ?? model.freeSpace?.freeBytes ?? 0
        let message = TidyState(detail: EdgeStates.freeOnDiskLine(free)) {
            SecondaryButton(title: EdgeStates.rescan, height: 32, horizontalPadding: 14, fill: Palette.raised) {
                scan.rescan()
            }
            .disabled(scan.isRunning)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        return Group {
            if inUse.isEmpty {
                message
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(EdgeStates.inUseHeader)
                            .font(.geist(size: 15, weight: .medium))
                            .foregroundStyle(Palette.text)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(inUse) { row in
                            CleanableRow(row: row, state: row.checkState(model.cleanableSelection), focused: false,
                                         focus: {}, toggle: {})
                        }
                        message
                            .frame(minHeight: 200)
                            .padding(.top, 22)
                    }
                    .padding(.top, 28)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 28)
                }
            }
        }
    }
}

/// 28 high, padding 12: the category icon in its color, the name (15 Medium) and the cleanable total in text2; the
/// name alone when nothing in the group can be cleaned.
private struct GroupHeader: View {
    let group: CleanableGroup

    var body: some View {
        HStack(spacing: 10) {
            Icon(name: group.icon, size: 17)
                .foregroundStyle(group.category.iconColor)
            HStack(spacing: 0) {
                Text(group.name).font(.geist(size: 15, weight: .medium)).foregroundStyle(Palette.text)
                if let size = group.headerSize {
                    Text(" " + size).font(.geist(size: 15)).foregroundStyle(Palette.secondary())
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
    }
}

/// The two-option control of Cleanable.html: 32 high, 3 padding, radius 16 on the selected fill; the chosen
/// option is raised, radius 13, 13 Medium.
struct SegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let chosen = value == selection
                Button { selection = value } label: {
                    Text(title)
                        .oneLineLabel()
                        .font(.geist(size: 13, weight: .medium))
                        .foregroundStyle(Palette.primaryOrSecondary(chosen, on: .selectedRow))
                        .padding(.horizontal, 14)
                        .frame(maxHeight: .infinity)
                        .background(chosen ? Palette.raised : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? [.isSelected] : [])
            }
        }
        .padding(3)
        .frame(height: 32)
        .background(Palette.selected, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
