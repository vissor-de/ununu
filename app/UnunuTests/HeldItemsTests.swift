// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuActions
import UnunuRules
import UnunuSafety

// Items that cannot be cleaned (in use right now, or kept by a rule): their real size, the In use and Kept tags,
// what VoiceOver reads, and totals that count only what can be cleaned.

private let gb: Int64 = 1_000_000_000

private func matched(_ id: String, _ category: RuleCategory = .developer, bytes: Int64 = gb,
                     reasons: [InUseReason] = [], path: String? = nil) -> MatchedItem {
    let rule = Rule(id: id, name: id, category: category, explain: "e", after: "a", safety: .safe, stage: 1,
                    source: "test", match: .path(PathMatch(paths: ["~/\(id)"])), action: RuleAction(preferred: .trash))
    let result = RuleMatchResult(ruleId: id, path: path ?? "/Users/test/\(id)", kind: .folder, allocatedSize: bytes,
                                 fileCount: 1, newestModification: nil, fullyReadable: true)
    return MatchedItem(result: result, rule: rule, inUse: reasons.isEmpty ? .free : .inUse(reasons))
}

private func rows(_ matches: [MatchedItem]) -> [RuleRow] {
    CleanableList.rows(CleanableList.items(from: matches))
}

private let newestIOS = InUseReason.newestRuntime(platform: "iOS", version: "27.2")

@Suite struct HeldItemsTests {
    @Test func everyReasonMapsToInUseOrKept() {
        #expect(HoldKind.of(.appRunning(name: "Claude")) == .inUse)
        #expect(HoldKind.of(.processRunning(name: "node")) == .inUse)
        #expect(HoldKind.of(.workingInProject(processName: "node", pid: 42)) == .inUse)
        #expect(HoldKind.of(.recentlyChanged(days: 3)) == .kept)
        #expect(HoldKind.of(newestIOS) == .kept)
        #expect(HoldKind.of(.newestRuntime(platform: "unknown", version: "unknown")) == .kept)
        #expect(HoldKind.of(.runtimeBooted(platform: "iOS", version: "27.2")) == .kept)
        // Open right now wins over a keep rule.
        #expect(HoldKind.of([newestIOS, .appRunning(name: "Simulator")]) == .inUse)
        #expect(HoldKind.of([newestIOS, .runtimeBooted(platform: "iOS", version: "27.2")]) == .kept)
        #expect(HoldKind.of([]) == nil)
        #expect(CleanableTag.kept.rawValue == "Kept" && CleanableTag.inUse.rawValue == "In use")
    }

    @Test func heldRowsShowTheirRealSize() throws {
        let all = rows([matched("runtime", bytes: 8_300_000_000, reasons: [newestIOS]),
                        matched("vm", bytes: 2 * gb, reasons: [.appRunning(name: "Claude")])])
        let runtime = try #require(all.first { $0.rule.id == "runtime" })
        let vm = try #require(all.first { $0.rule.id == "vm" })
        #expect(runtime.isDisabled && runtime.bytes == 0)
        #expect(runtime.shownBytes == 8_300_000_000 && runtime.diskBytes == 8_300_000_000)
        #expect(runtime.tag == .kept && runtime.hold == .kept)
        #expect(runtime.holdReason == "Newest iOS runtime (27.2)")
        #expect(vm.tag == .inUse && vm.shownBytes == 2 * gb && vm.holdReason == "Claude is open")
        // A row with something to clean shows what can be cleaned.
        let free = rows([matched("npm", bytes: gb)])[0]
        #expect(free.hold == nil && free.shownBytes == gb && free.tag == .safe)
    }

    @Test func voiceOverReadsSizeKindAndReason() throws {
        let runtime = rows([matched("iOS runtime", bytes: 8_300_000_000, reasons: [newestIOS])])[0]
        #expect(AccessibilityText.cleanableRow(name: runtime.name, tag: runtime.tag.rawValue, bytes: runtime.shownBytes,
                                               state: .empty, held: (try #require(runtime.hold), try #require(runtime.holdReason)))
                == "iOS runtime, 8.3 gigabytes, kept, Newest iOS runtime (27.2)")
        #expect(AccessibilityText.cleanableRow(name: "Claude VM bundles", tag: "In use", bytes: 2_100_000_000,
                                               state: .empty, held: (.inUse, "Claude is open"))
                == "Claude VM bundles, 2.1 gigabytes, in use, Claude is open")
    }

    @Test func totalsCountOnlyWhatCanBeCleaned() {
        let held = rows([matched("runtime", .developer, bytes: 8 * gb, reasons: [newestIOS]),
                         matched("vm", .aiTools, bytes: 2 * gb, reasons: [.appRunning(name: "Claude")])])
        #expect(CleanableList.header(held) == "Nothing to clean right now")
        #expect(CleanableList.cleanableRows(held).isEmpty)
        for group in CleanableList.groups(held) {
            #expect(group.bytes == 0 && group.headerSize == nil, "the name alone")
        }
        let mixed = rows([matched("runtime", .developer, bytes: 8 * gb, reasons: [newestIOS]),
                          matched("npm", .developer, bytes: gb)])
        #expect(CleanableList.header(mixed) == "1 item, up to 1.0 GB")
        #expect(CleanableList.groups(mixed)[0].headerSize == "1.0 GB")
        #expect(EdgeStates.nothingToCleanNow == "Nothing to clean right now")
    }

    @Test func detailLine() {
        let kept = rows([matched("runtime", bytes: 8 * gb, reasons: [newestIOS])])[0]
        #expect(kept.detailLine == "Kept, nothing to clean here")
        let inUse = rows([matched("vm", bytes: 2 * gb, reasons: [.processRunning(name: "node")])])[0]
        #expect(inUse.detailLine == "In use, nothing to clean here")
        let partly = rows([matched("nm", bytes: 3 * gb, reasons: [.appRunning(name: "Xcode")], path: "/Users/test/a"),
                           matched("nm", bytes: 4_400_000_000, path: "/Users/test/b")])[0]
        #expect(partly.diskBytes == 7_400_000_000 && partly.bytes == 4_400_000_000)
        #expect(partly.detailLine == "Up to 4.4 GB can be cleaned")
        #expect(partly.detailLine == SizeLabels.canBeCleaned(partly.bytes))
        let whole = rows([matched("npm", bytes: gb)])[0]
        #expect(whole.detailLine == nil)
    }
}
