// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI

@main
struct UnunuApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var model: AppModel { delegate.model }

    var body: some Scene {
        Window("Ununu", id: "main") {
            RootView(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: RootView.shellSize.width, height: RootView.shellSize.height)
        // Onboarding is fixed at 720 × 640; the shell is 1100 × 700 to 1680 × 1050.
        .windowResizability(.contentSize)
        .commands {
            SectionCommands(model: model)
            SelectionCommands(model: model)
        }

        // Cmd+, and the app menu open it.
        Settings {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
    }
}

/// Cmd+1 to Cmd+5 select the five sections (View menu). Disabled during onboarding.
struct SectionCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(before: .sidebar) {
            ForEach(AppSection.allCases) { section in
                Button(section.title) { model.select(section) }
                    .keyboardShortcut(KeyEquivalent(section.shortcutDigit), modifiers: .command)
                    .disabled(!model.onboardingCompleted || model.isCleaning)
            }
            Divider()
        }
    }
}

/// The Edit menu's pasteboard group, rebuilt so Cmd+A selects all Cleanable items while Cleanable is the active
/// section and no text field has focus, and Shift+Cmd+A deselects them. Everywhere else Cut, Copy, Paste, Delete
/// and Select All go to the focused text as usual.
struct SelectionCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { send(#selector(NSText.cut(_:))) }
                .keyboardShortcut("x", modifiers: .command)
            Button("Copy") { send(#selector(NSText.copy(_:))) }
                .keyboardShortcut("c", modifiers: .command)
            Button("Paste") { send(#selector(NSText.paste(_:))) }
                .keyboardShortcut("v", modifiers: .command)
            Button("Delete") { send(#selector(NSText.delete(_:))) }
            Button("Select All") {
                if model.isCleanableActive && !Self.textHasFocus {
                    model.selectAll()
                } else {
                    send(#selector(NSResponder.selectAll(_:)))
                }
            }
            .keyboardShortcut("a", modifiers: .command)
            Button("Deselect All") {
                if model.isCleanableActive && !Self.textHasFocus { model.deselectAll() }
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .disabled(!model.isCleanableActive)
        }
    }

    private func send(_ action: Selector) {
        NSApp.sendAction(action, to: nil, from: nil)
    }

    /// A text field or text view is editing: Cmd+A belongs to its text.
    @MainActor static var textHasFocus: Bool {
        NSApp.keyWindow?.firstResponder is NSText
    }
}

/// Owns the app state and asks before quitting while a clean runs.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppModel.applyAppearance(model.settings.appearance)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isCleaning else { return .terminateNow }
        // Already stopping to quit: AppModel quits once the run has ended.
        if model.quitWhenCleanEnds { return .terminateCancel }
        if CleaningAlert.askToStop() { model.stopAndQuitWhenCleanEnds() }
        return .terminateCancel
    }
}

/// "Ununu is cleaning": Stop after this step, or Keep cleaning (also Escape).
@MainActor
enum CleaningAlert {
    /// True for "Stop after this step".
    static func askToStop() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Ununu is cleaning"
        alert.informativeText = "The step that is running finishes, then Ununu stops and quits. Nothing after it starts."
        alert.addButton(withTitle: "Stop after this step")
        alert.addButton(withTitle: "Keep cleaning").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }
}

/// Puts a delegate in front of the main window's own one, so closing the window while a clean runs asks first.
/// Every other delegate call goes to SwiftUI's delegate unchanged.
struct WindowCloseGuard: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> GuardView { GuardView(model: model) }
    func updateNSView(_ view: GuardView, context: Context) { view.install() }

    final class GuardView: NSView {
        let model: AppModel
        private var proxy: CloseGuardDelegate?

        init(model: AppModel) {
            self.model = model
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        private var keyObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            install()
            // SwiftUI may set its own delegate again later; check each time the window becomes key, so the
            // "Ununu is cleaning" guard is never silently dropped.
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
            keyObserver = nil
            guard let window else { return }
            keyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.install() }
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil, let keyObserver {
                NotificationCenter.default.removeObserver(keyObserver)
                self.keyObserver = nil
            }
        }

        func install() {
            guard let window, !(window.delegate is CloseGuardDelegate) else { return }
            let proxy = CloseGuardDelegate(original: window.delegate, model: model)
            self.proxy = proxy
            window.delegate = proxy
        }
    }
}

final class CloseGuardDelegate: NSObject, NSWindowDelegate {
    // Set once in init and only read afterwards; AppKit calls the forwarding methods on the main thread, but they
    // are nonisolated overrides of NSObject, so the compiler cannot see that.
    nonisolated(unsafe) private weak var original: (any NSWindowDelegate)?
    private let model: AppModel

    init(original: (any NSWindowDelegate)?, model: AppModel) {
        self.original = original
        self.model = model
    }

    override nonisolated func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    override nonisolated func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if model.isCleaning {
            if !model.quitWhenCleanEnds && CleaningAlert.askToStop() { model.stopAndQuitWhenCleanEnds() }
            return false
        }
        return original?.windowShouldClose?(sender) ?? true
    }
}

