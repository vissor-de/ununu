// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI
import UnunuActions
import UnunuScan

/// The Settings window (design/source/Settings.html): 720 × 640, the five tabs at the top, one tab's sections below.
/// The window background is the signature gradient in light and flat #1F1E1D in dark.
struct SettingsView: View {
    static let size = CGSize(width: 720, height: 640)
    let model: AppModel
    private var settings: SettingsStore { model.settings }

    var body: some View {
        VStack(spacing: 0) {
            // The system draws the traffic lights and the title here (18 pt inset, 12 pt row).
            Color.clear.frame(height: 30)
            tabBar
            Rectangle().fill(Palette.separator).frame(height: 1)
            Group {
                switch settings.lastTab {
                case .general: GeneralTab(settings: settings, history: model.history)
                case .scanning: ScanningTab(settings: settings)
                case .rules: RulesTab(rules: model.rulesInfo)
                case .access: AccessTab()
                case .about: AboutTab()
                }
            }
            .padding(.top, 28)
            .padding(.horizontal, 48)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(SignatureGradient(variant: .window))
        .background(SettingsWindowConfigurator(title: settings.lastTab.title))
        .ignoresSafeArea()
        // Closing Settings is the next visit to whatever the main window shows.
        .onDisappear { model.rescanIfStale() }
    }

    /// 88 × 56 tabs, 4 apart, radius 12: a 20 pt icon above a 12 pt Medium label.
    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(SettingsTab.allCases) { tab in
                let chosen = settings.lastTab == tab
                Button { settings.lastTab = tab } label: {
                    VStack(spacing: 4) {
                        Icon(name: tab.icon, size: 20)
                        Text(tab.title)
                            .oneLineLabel()
                            .font(.geist(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Palette.primaryOrSecondary(chosen, on: .gradientWindow))
                    .frame(width: 88, height: 56)
                    .background(chosen ? Palette.selected : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
    }
}

// MARK: - Section pattern

/// The Settings window: content under a transparent title bar (so the gradient fills it), not resizable, titled
/// with the open tab.
private struct SettingsWindowConfigurator: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.title = title
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.styleMask.remove(.resizable)
            window.isMovableByWindowBackground = false
        }
    }
}
