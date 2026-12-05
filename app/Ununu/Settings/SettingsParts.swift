// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI
import UnunuActions
import UnunuScan

/// A list section: the title (15 Medium) and the sub line (13 text2) on one line, then the content, 10 apart.
struct SettingsListSection<Content: View>: View {
    let title: String
    let sub: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.geist(size: 15, weight: .medium)).foregroundStyle(Palette.text)
                Spacer(minLength: 16)
                Text(sub).font(.geist(size: 13)).foregroundStyle(Palette.secondary(on: .gradientWindow))
            }
            content
        }
    }
}

/// A control section: the title over the sub line (3 apart) on the left, the control on the right.
struct SettingsControlSection<Control: View, Extra: View>: View {
    let title: String
    let sub: String
    @ViewBuilder let control: Control
    @ViewBuilder var extra: Extra

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.geist(size: 15, weight: .medium)).foregroundStyle(Palette.text)
                Text(sub).font(.geist(size: 13)).foregroundStyle(Palette.secondary(on: .gradientWindow))
                extra
            }
            Spacer(minLength: 0)
            control
        }
    }
}

extension SettingsControlSection where Extra == EmptyView {
    init(title: String, sub: String, @ViewBuilder control: () -> Control) {
        self.init(title: title, sub: sub, control: control, extra: { EmptyView() })
    }
}

/// The bordered list box: radius 14, a 1 pt line border, rows separated by top lines (none above the first).
struct SettingsBox<Row: View>: View {
    let count: Int
    @ViewBuilder let row: (Int) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                if index > 0 { Rectangle().fill(Palette.separator).frame(height: 1) }
                row(index)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.separator, lineWidth: 1))
    }
}

/// A 52 pt row: padding 0 8 0 16, 12 apart.
struct SettingsRow<Content: View>: View {
    var trailing: CGFloat = 8
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) { content }
            .padding(.leading, 16)
            .padding(.trailing, trailing)
            .frame(height: 52)
    }
}

/// A folder row: the icon (18), the path with ~, and a 32 pt remove button with a 16 pt x in text2 (text with Increase
/// Contrast).
struct FolderRow: View {
    let icon: IconName
    let iconColor: Color
    let path: String
    let remove: () -> Void

    var body: some View {
        SettingsRow {
            Icon(name: icon, size: 18).foregroundStyle(iconColor)
            Text(path)
                .font(.geist(size: 14))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: remove) {
                Icon(name: .x, size: 16)
                    .foregroundStyle(Palette.iconButton)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(PressFeedback())
            .accessibilityLabel("Remove \(path)")
        }
    }
}

/// "Add folder": 32 high, padding 0 14 0 10, a 15 pt plus, 6 apart, raised fill with the strong line.
struct AddFolderButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Icon(name: .plus, size: 15)
                Text("Add folder").oneLineLabel().font(.geist(size: 13, weight: .medium))
            }
            .foregroundStyle(Palette.text)
            .padding(.leading, 10)
            .padding(.trailing, 14)
            .frame(height: 32)
            .background(Palette.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.lineStrong, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressFeedback())
    }
}

/// An open panel for folders only. Calls `add` with each chosen folder.
@MainActor
func chooseFolders(_ add: @escaping (String) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = true
    panel.canCreateDirectories = false
    panel.prompt = "Add"
    let done: (NSApplication.ModalResponse) -> Void = { response in
        guard response == .OK else { return }
        for url in panel.urls { add(url.path) }
    }
    if let window = NSApp.keyWindow {
        panel.beginSheetModal(for: window, completionHandler: done)
    } else {
        done(panel.runModal())
    }
}

// MARK: - General
