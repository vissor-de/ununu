// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import Foundation
import Observation
import UnunuScan

/// The Full Disk Access screen's state besides the live status: opening System Settings, and noticing when macOS
/// may need Ununu to reopen before it sees the change.
@MainActor
@Observable
final class FullDiskAccessWatcher {
    /// How long after coming back from System Settings the status may still be denied before the hint shows.
    fileprivate static let reopenHintDelay: Duration = .seconds(3)

    private(set) var showsReopenHint = false

    @ObservationIgnored private var openedSettings = false
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    @ObservationIgnored private var hintTask: Task<Void, Never>?

    /// Opens Privacy and Security, Full Disk Access. Changes no setting.
    func openSettings() {
        openedSettings = true
        NSWorkspace.shared.open(Links.fullDiskAccessSettings)
    }

    func start() {
        guard activeObserver == nil else { return }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.appBecameActive() }
        }
    }

    func stop() {
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        activeObserver = nil
        hintTask?.cancel()
        hintTask = nil
    }

    private func appBecameActive() {
        guard openedSettings else { return }
        hintTask?.cancel()
        hintTask = Task { [weak self] in
            try? await Task.sleep(for: Self.reopenHintDelay)
            guard !Task.isCancelled else { return }
            if await AppModel.fullDiskAccessStatus() != .granted {
                self?.showsReopenHint = true
            }
        }
    }

    /// Starts a new instance of this app bundle and reports whether it is running on its own. Injected in tests.
    typealias Launcher = @MainActor (URL) async -> Bool

    /// The onboarding line when reopening failed.
    static let reopenFailedText = "Ununu could not reopen itself. Quit it and open it again from Applications."

    /// Set when the new instance did not start: this one stays open and the step says so, with a Quit button.
    private(set) var reopenFailed = false

    @ObservationIgnored private let launcher: Launcher
    @ObservationIgnored private let quit: @MainActor () -> Void

    init(launcher: @escaping Launcher = FullDiskAccessWatcher.launchNewInstance,
         quit: @escaping @MainActor () -> Void = { NSApplication.shared.terminate(nil) }) {
        self.launcher = launcher
        self.quit = quit
    }

    /// Starts a new instance of this app bundle through Launch Services and quits this one only once the new one is
    /// running. The onboarding step is already stored, so the new instance opens on Full Disk Access again. When the
    /// new instance cannot start, this one stays open and the step shows `reopenFailedText`.
    func reopen() async {
        reopenFailed = false
        if await launcher(Bundle.main.bundleURL) {
            quit()
        } else {
            reopenFailed = true
        }
    }

    /// The step's Quit button after a failed reopen.
    func quitAfterFailedReopen() { quit() }

    /// `NSWorkspace.openApplication` with a new instance. Success only when Launch Services reports no error, names a
    /// process other than this one, and that process finishes launching within 10 seconds without ending.
    static func launchNewInstance(_ url: URL) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        let pid: pid_t? = await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
                continuation.resume(returning: error == nil ? app?.processIdentifier : nil)
            }
        }
        guard let pid, pid != ProcessInfo.processInfo.processIdentifier else { return false }
        for _ in 0..<50 {
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
            if app.isFinishedLaunching { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }
}
