// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import AppKit
import UnunuActions

/// The clean run: Review's plan through CleanSession, then Done.
extension AppModel {
    /// Runs the plan from Review: unticked Review first items are left out (CleanRequest). Shows Cleaning in place
    /// of Review, then Done. Every removal goes through CleanSession, CleanExecutor and the SafetyGuard final check.
    func startClean(plan: CleanPlan, emptyTrash: Bool) {
        guard !isCleaning, let review else { return }
        let request = CleanRequest.make(plan: plan, tickedReview: review.tickedReview, emptyTrash: emptyTrash)
        guard !request.plan.steps.isEmpty else { return }
        let cancellation = CleanCancellation()
        cleanCancellation = cancellation
        let fallbackFree = review.freeNow, fallbackTotal = review.totalBytes
        cleaning = CleaningModel(plan: request.plan, startedAt: Date())
        done = nil
        self.review = nil
        section = .cleanable
        scan.cleaningInProgress = true
        let session = makeSession()

        cleanTask = Task { [weak self] in
            // The estimate is checked once a second as well as on every event. The ticker ends with this task.
            let ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    self?.cleaning?.updateEstimate(now: Date())
                }
            }
            defer { ticker.cancel() }
            var entry: HistoryEntry?
            var failure: String?
            for await event in session.run(request.plan, cancellation: cancellation,
                                           emptyTrashedItems: request.emptyTrashedItems) {
                switch event {
                case .clean(let event): self?.cleaning?.apply(event, now: Date())
                case .finished(let finished): entry = finished
                case .failed(let message): failure = failure ?? message
                }
            }
            self?.finishClean(entry: entry, failure: failure, fallbackFree: fallbackFree, fallbackTotal: fallbackTotal)
        }
    }

    private func finishClean(entry: HistoryEntry?, failure: String?, fallbackFree: Int64, fallbackTotal: Int64) {
        guard let cleaning else { return }
        done = DoneModel(entry: entry, failure: failure, cleaning: cleaning, fallbackFree: fallbackFree,
                         fallbackTotal: fallbackTotal)
        self.cleaning = nil
        cleanCancellation = nil
        cleanTask = nil
        scan.cleaningInProgress = false
        // The selection pointed at what was just cleaned.
        selectionState.reset([])
        focusedRowID = nil
        // The disk changed: Large files searches again on its next open; leaving Done scans again.
        stale.cleanFinished()
        // The History notice about an unreadable file shows until the next clean.
        history.clearUnreadableNotice()
        history.checkHasHistory()
        Task { await freeSpaceMonitor.refresh(after: .clean) }
        if quitWhenCleanEnds { NSApp.terminate(nil) }
    }

    /// "Stop after this step": the running step finishes (all its items, or its command until it exits by itself),
    /// then nothing after it starts. Never terminates a command.
    func stopClean() {
        guard isCleaning else { return }
        cleaning?.requestStop()
        cleanCancellation?.stopAfterCurrentStep()
    }

    /// The quit or close alert's "Stop after this step": stops, then quits once the run has ended.
    func stopAndQuitWhenCleanEnds() {
        quitWhenCleanEnds = true
        stopClean()
    }

    /// Done and Show history: leaves Done for `section` and scans again, since the disk changed.
    func closeDone(to section: AppSection) {
        // Show history opens with this run selected.
        if section == .history { history.open(selecting: done?.entryId) }
        done = nil
        self.section = section
        scan.rescan()
        rescanIfStale()
    }
}
