// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import SwiftUI

/// The ways back up on the Space map that do not go through a button: Escape, the mouse back button and the trackpad
/// swipe. They are read from the window's own event stream (a local monitor), before any view sees them, so no
/// focused view, hidden button or macOS version can swallow them.
enum BackGesture {
    /// The Escape key.
    static let escapeKeyCode: UInt16 = 53
    /// The back button of a mouse (button 4, numbered from 0).
    static let mouseBackButton = 3

    /// A two-finger horizontal swipe, as macOS sends it when "Swipe between pages" is set to two fingers: scroll
    /// events with phases. Fingers moving right means back, as in Safari and Finder. Pure, so it is tested.
    struct SwipeTracker: Equatable, Sendable {
        enum Phase: Sendable { case began, changed, ended, other }

        /// How far the fingers move to the right before it counts, in points.
        static let threshold: Double = 60

        private var fingersX: Double = 0
        private var fingersY: Double = 0
        private var tracking = false
        private var fired = false

        /// One scroll event. `naturalScrolling` is the event's isDirectionInvertedFromDevice: with it the deltas go
        /// the way the fingers go, without it the other way. True once per gesture, when it means back.
        mutating func feed(phase: Phase, deltaX: Double, deltaY: Double, naturalScrolling: Bool) -> Bool {
            switch phase {
            case .began:
                self = SwipeTracker()
                tracking = true
            case .changed:
                guard tracking else { return false }
            case .ended, .other:
                tracking = false
                return false
            }
            let sign: Double = naturalScrolling ? 1 : -1
            fingersX += sign * deltaX
            fingersY += sign * deltaY
            guard !fired, fingersX >= Self.threshold, abs(fingersX) > 2 * abs(fingersY) else { return false }
            fired = true
            return true
        }
    }

    /// A scroll event's phase for SwipeTracker. Fingers resting for a moment (stationary) keep the gesture going.
    static func phase(began: Bool, continuing: Bool, ended: Bool) -> SwipeTracker.Phase {
        began ? .began : continuing ? .changed : ended ? .ended : .other
    }

    /// A three-finger swipe event (System Settings set to three fingers): back when its deltaX is positive.
    static func swipeMeansBack(deltaX: Double) -> Bool { deltaX > 0 }
}

/// Watches the Space map's window for Escape, the mouse back button and the swipe while the map is shown.
@MainActor
final class BackGestureMonitor {
    private var monitor: Any?
    private var swipe = BackGesture.SwipeTracker()
    private weak var window: NSWindow?
    private var canGoBack: () -> Bool = { false }
    private var goBack: () -> Void = {}

    /// The window the map is in, from WindowAnchor.
    func attach(_ window: NSWindow?) { self.window = window }

    func start(canGoBack: @escaping () -> Bool, goBack: @escaping () -> Void) {
        self.canGoBack = canGoBack
        self.goBack = goBack
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseUp, .scrollWheel, .swipe]) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return consumed ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// True when the event went back a level (and is used up).
    private func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
        switch event.type {
        case .keyDown:
            // Escape with no modifiers, and not while a text field is editing (Escape belongs to it there).
            guard event.keyCode == BackGesture.escapeKeyCode,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.function, .numericPad]).isEmpty,
                  !(window.firstResponder is NSText) else { return false }
            return back()
        case .otherMouseUp:
            guard event.buttonNumber == BackGesture.mouseBackButton else { return false }
            return back()
        case .swipe:
            guard BackGesture.swipeMeansBack(deltaX: Double(event.deltaX)) else { return false }
            return back()
        case .scrollWheel:
            guard NSEvent.isSwipeTrackingFromScrollEventsEnabled, event.momentumPhase.isEmpty else { return false }
            let phase = BackGesture.phase(began: event.phase.contains(.began),
                                          continuing: event.phase.contains(.changed) || event.phase.contains(.stationary),
                                          ended: event.phase.contains(.ended) || event.phase.contains(.cancelled))
            let fires = swipe.feed(phase: phase, deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY),
                                   naturalScrolling: event.isDirectionInvertedFromDevice)
            if fires { _ = back() }
            // Scroll events go on to the view either way; the map does not scroll.
            return false
        default:
            return false
        }
    }

    private func back() -> Bool {
        guard canGoBack() else { return false }
        goBack()
        return true
    }
}

/// A zero-size view that tells the monitor which window the map is in. It never takes clicks.
struct WindowAnchor: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.found = found
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.found = found
        found(view.window)
    }

    final class AnchorView: NSView {
        var found: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            found?(window)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
