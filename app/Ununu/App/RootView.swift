// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI

/// Onboarding on first launch, the shell afterwards, in the one window. When onboarding ends the window grows to
/// the shell size, centered on the screen. The shell is 1100 × 700 to 1680 × 1050 and never full screen.
struct RootView: View {
    fileprivate static let onboardingSize = CGSize(width: 720, height: 640)
    static let shellSize = CGSize(width: 1360, height: 780)
    fileprivate static let shellMinimum = CGSize(width: 1100, height: 700)
    fileprivate static let shellMaximum = CGSize(width: 1680, height: 1050)

    let model: AppModel
    @State private var window: NSWindow?

    var body: some View {
        Group {
            if model.onboardingCompleted {
                MainWindow(model: model)
                    .frame(minWidth: Self.shellMinimum.width, idealWidth: Self.shellSize.width, maxWidth: Self.shellMaximum.width,
                           minHeight: Self.shellMinimum.height, idealHeight: Self.shellSize.height,
                           maxHeight: Self.shellMaximum.height)
            } else {
                OnboardingView(model: model)
                    .frame(width: Self.onboardingSize.width, height: Self.onboardingSize.height)
            }
        }
        .background(WindowReader { found in
            guard window !== found else { return }
            window = found
            Self.disableFullScreen(found)
            if !model.onboardingCompleted { found.center() }
        })
        .onChange(of: model.onboardingCompleted) { _, completed in
            guard completed, let window else { return }
            // After SwiftUI applied the shell's size limits.
            DispatchQueue.main.async { Self.resize(window, toContent: Self.shellSize) }
        }
    }

    /// No full screen: the green button zooms the window, up to the shell's maximum size.
    fileprivate static func disableFullScreen(_ window: NSWindow) {
        window.collectionBehavior.remove(.fullScreenPrimary)
        window.collectionBehavior.remove(.fullScreenAllowsTiling)
        window.collectionBehavior.insert(.fullScreenNone)
    }

    /// Sets the content size and centers the window on its screen.
    fileprivate static func resize(_ window: NSWindow, toContent size: CGSize) {
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            frame.size.width = min(frame.width, visible.width)
            frame.size.height = min(frame.height, visible.height)
            frame.origin = NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2)
        }
        window.setFrame(frame, display: true, animate: true)
    }
}

/// Hands over the NSWindow the view lives in.
private struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onWindow = onWindow
    }

    final class ReaderView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }
}
