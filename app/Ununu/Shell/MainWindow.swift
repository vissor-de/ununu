// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import SwiftUI

/// The main window: edge-to-edge sidebar with the traffic lights over it, a 1 pt divider, and the main area with
/// its section header. Matches design/screens/Overview.png and Overview-dark.png.
struct MainWindow: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
                .frame(width: Sidebar.width - 1)
            Rectangle()
                .fill(Palette.separator)
                .frame(width: 1)
            Group {
                switch model.section {
                case .overview:
                    OverviewScreen(model: model)
                case .cleanable:
                    if model.done != nil {
                        DoneScreen(model: model)
                    } else if model.cleaning != nil {
                        CleaningScreen(model: model)
                    } else if model.review != nil {
                        ReviewScreen(model: model)
                    } else {
                        CleanableScreen(model: model)
                    }
                case .spaceMap:
                    SpaceMapScreen(model: model)
                case .largeFiles:
                    LargeFilesScreen(model: model)
                case .history:
                    HistoryScreen(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.window)
        }
        .background(Palette.window)
        .background(WindowCloseGuard(model: model))
        .ignoresSafeArea()
        .task {
            model.start()
            model.scan.start()
        }
        // VoiceOver hears when a scan or a clean finishes, once.
        .onChange(of: model.scan.phase) { old, phase in
            guard phase == .done, old != .done else { return }
            Announce.post(AccessibilityText.scanFinished(failed: model.scan.scanFailed,
                                                         readyToFreeBytes: model.overviewMetrics?.readyToFreeBytes))
        }
        .onChange(of: model.done?.title) { old, title in
            guard old == nil, let title, let done = model.done else { return }
            Announce.post(AccessibilityText.cleanFinished(title: title, freedBytes: done.freedBytes))
        }
    }
}
