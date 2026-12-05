// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI
import UnunuScan

/// Large files (design/source/Large.html): the user's own big files, in two views. The only place Ununu shows
/// personal files, over a size the user picks (500 MB by default). It looks only while this screen is open, never selects anything, and never removes in bulk:
/// Show in Finder and Move to Trash act on the one row the user picked.
struct LargeFilesScreen: View {
    let model: AppModel
    private var controller: LargeFilesController { model.largeFiles }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The row the arrow keys are on; Return selects it.
    @State private var focusedPath: String?
    @FocusState private var listFocused: Bool

    var body: some View {
        // Rule matches belong to Cleanable; Never touch folders are never listed.
        let files = model.shownLargeFiles(now: Date())
        VStack(spacing: 0) {
            SectionHeader(title: "Large files")
            // An incomplete search is said by this notice only, so the message is never shown twice.
            NoticeSlot(notice: model.notice(for: .largeFiles), leading: 40, trailing: 40, top: 32) { model.perform($0) }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 28) {
                    summary(files)
                    list(files)
                }
                .padding(.top, 32)
                .padding(.horizontal, 40)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .background {
            // Escape clears the selection.
            Button("") { controller.clearSelection() }
                .keyboardShortcut(.cancelAction)
                .disabled(controller.selectedPath == nil)
                .opacity(0)
                .focusable(false)
                .accessibilityHidden(true)
        }
        .onAppear { controller.appear(excludedPaths: model.largeFilesExcludedPaths) }
        .onDisappear { controller.disappear() }
    }

    // MARK: Summary

    private func summary(_ files: [LargeFile]) -> some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                if controller.isSearching {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Palette.skeleton)
                        .frame(width: 220, height: 48)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                } else {
                    bigNumber(files)
                }
                Text(subText)
                    .font(.geist(size: 14))
                    .foregroundStyle(Palette.secondary())
                    .numericTransition(reduceMotion)
            }
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                // The size choice of the Large view; Not opened in a year keeps its 100 MB floor.
                SecondaryMenu(title: model.settings.largeFilesSize.title,
                              selection: Binding(get: { model.settings.largeFilesSize }, set: { size in
                                  model.settings.largeFilesSize = size
                                  controller.clearSelection()
                              }),
                              options: LargeFilesSize.allCases.map { ($0, $0.title) })
                    .disabled(controller.view != .large)
                SegmentedControl(selection: Binding(get: { controller.view }, set: { view in
                                     controller.view = view
                                     controller.clearSelection()
                                 }),
                                 options: LargeFilesView.allCases.map { ($0, $0.title) })
                    .fixedSize()
            }
        }
    }

    private func bigNumber(_ files: [LargeFile]) -> some View {
        let size = ByteSize(LargeFilesModel.total(files))
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(size.number)
                .geist(size: 64, weight: .light, lineHeight: 64)
                .tracking(-3.2)
                .numericTransition(reduceMotion)
            Text(size.unit)
                .font(.geist(size: 18, weight: .medium))
            Text(LargeFilesModel.countText(files.count))
                .font(.geist(size: 18))
                .foregroundStyle(Palette.secondary())
                .padding(.leading, 6)
        }
        .foregroundStyle(Palette.text)
        .accessibilityElement(children: .combine)
    }

    private var subText: String {
        if controller.isSearching {
            let count = controller.filesLookedAt
            return "Looking through your home folder, \(OverviewStatus.fileCount(count)) \(count == 1 ? "file" : "files") so far"
        }
        if case .failed = controller.phase { return "The search could not finish." }
        return controller.view.subText(model.settings.largeFilesSize)
    }

    // MARK: List

    @ViewBuilder
    private func list(_ files: [LargeFile]) -> some View {
        if controller.isSearching || controller.phase == .idle {
            VStack(spacing: 8) {
                ForEach(0..<CategoryList.barWidths.count, id: \.self) { index in
                    PlaceholderRow(barWidth: CategoryList.barWidths[index], opacity: CategoryList.scanningOpacities[index])
                }
            }
        } else if files.isEmpty {
            Text(controller.view.emptyText(model.settings.largeFilesSize))
                .font(.geist(size: 14))
                .foregroundStyle(Palette.secondary())
                .frame(maxWidth: .infinity)
                .padding(.top, 80)
        } else {
            let paths = files.map(\.path)
            VStack(spacing: 0) {
                ForEach(files, id: \.path) { file in
                    LargeFileRow(file: file,
                                 selected: controller.selectedPath == file.path,
                                 focused: listFocused && focusedPath == file.path,
                                 moving: controller.moving.contains(file.path),
                                 error: controller.errors[file.path],
                                 select: {
                                     focusedPath = file.path
                                     controller.toggleSelection(file.path)
                                 },
                                 showInFinder: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) },
                                 moveToTrash: { Task { await controller.moveToTrash(file) } })
                        .transition(.opacity)
                }
            }
            // The rows take the keyboard as one list: the arrows move between rows, Return selects, Escape clears.
            // Show in Finder and Move to Trash follow in Tab order once a row is selected.
            .focusableContainer()
            .focused($listFocused)
            .onKeyPress(.upArrow) { focusedPath = KeyboardFocus.move(focusedPath, by: -1, in: paths); return .handled }
            .onKeyPress(.downArrow) { focusedPath = KeyboardFocus.move(focusedPath, by: 1, in: paths); return .handled }
            .onKeyPress(.return) {
                guard let path = focusedPath, paths.contains(path) else { return .ignored }
                controller.select(path)
                return .handled
            }
            .onKeyPress(.escape) {
                guard controller.selectedPath != nil else { return .ignored }
                controller.clearSelection()
                return .handled
            }
            .onChange(of: listFocused) { _, focused in
                if focused && (focusedPath.map { !paths.contains($0) } ?? true) {
                    focusedPath = controller.selectedPath ?? paths.first
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: files.map(\.path))
        }
    }
}

/// One file: 64 high, radius 14, padding 0 16 0 12, gap 16. The selected row has the selected fill and shows its two
/// actions in place of the when column. A failed Move to Trash says why under the row.
private struct LargeFileRow: View {
    let file: LargeFile
    let selected: Bool
    /// The arrow keys are on this row: it shows the selected fill, like a selected row.
    var focused = false
    let moving: Bool
    let error: String?
    let select: () -> Void
    let showInFinder: () -> Void
    let moveToTrash: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                tile
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name)
                        .font(.geist(size: 14, weight: .medium))
                        .foregroundStyle(Palette.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(LargeFilesModel.folderText(file.path))
                        .font(.geist(size: 13))
                        .foregroundStyle(Palette.secondary(on: highlighted ? .selectedRow : .window))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected {
                    HStack(spacing: 8) {
                        SecondaryButton(title: "Show in Finder", height: 32, horizontalPadding: 14, fill: Palette.raised,
                                        action: showInFinder)
                        SecondaryButton(title: "Move to Trash", height: 32, horizontalPadding: 14, fill: Palette.raised,
                                        action: moveToTrash)
                            .disabled(moving)
                    }
                    .fixedSize()
                } else {
                    Text(LargeFilesModel.whenText(file.lastUse, now: Date()))
                        .font(.geist(size: 13))
                        .foregroundStyle(Palette.secondary(on: highlighted ? .selectedRow : .window))
                        .lineLimit(1)
                        .frame(width: 220, alignment: .leading)
                }
                size
            }
            .padding(.leading, 12)
            .padding(.trailing, 16)
            .frame(height: 64)
            .background(highlighted ? Palette.selected : Color.clear,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .selectionBorder(selected, cornerRadius: 14)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onTapGesture(perform: select)

            if let error {
                Text(error)
                    .font(.geist(size: 13))
                    .foregroundStyle(Palette.errorText)
                    .padding(.leading, 68)
                    .padding(.bottom, 8)
            }
        }
        // The row is one element with a summary; once selected, its two buttons follow it.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AccessibilityText.largeFile(name: file.name, bytes: file.allocatedSize, selected: selected))
        .accessibilityValue(LargeFilesModel.folderText(file.path))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
        .accessibilityAction(named: selected ? "Deselect" : "Select", select)
    }

    /// Selected, or the row the arrow keys are on: both show the selected fill.
    private var highlighted: Bool { selected || focused }

    private var tile: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Icon(name: LargeFilesModel.icon(for: file), size: 20)
            .foregroundStyle(Palette.secondary())
            .frame(width: 40, height: 40)
            .background(Palette.raised, in: shape)
            .overlay(shape.strokeBorder(Palette.separator, lineWidth: 1))
            .accessibilityHidden(true)
    }

    private var size: some View {
        let size = ByteSize(file.allocatedSize)
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(size.number)
                .font(.geist(size: 24, weight: .light))
                .tracking(-0.72)
            Text(size.unit)
                .font(.geist(size: 13, weight: .medium))
        }
        .foregroundStyle(Palette.text)
        .lineLimit(1)
        .frame(width: 110, alignment: .trailing)
    }
}
