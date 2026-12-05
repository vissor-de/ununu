// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuActions
import UnunuRules
import UnunuSafety

/// The tag on a Cleanable row (design/README.md color table).
enum CleanableTag: String, Sendable {
    case safe = "Safe"
    case rebuildable = "Rebuildable"
    case reviewFirst = "Review first"
    case inUse = "In use"
    case kept = "Kept"
}

/// Why an item that cannot be cleaned is held back. In use: open or running right now. Kept: a rule keeps it on
/// purpose. Both show their tag in the same style.
enum HoldKind: Sendable, Equatable {
    case inUse, kept

    /// Every in-use reason maps to one of the two.
    static func of(_ reason: InUseReason) -> HoldKind {
        switch reason {
        case .appRunning, .processRunning, .workingInProject: .inUse
        case .recentlyChanged, .newestRuntime, .runtimeBooted: .kept
        }
    }

    /// In use when any reason is in use (it is open right now, whatever else keeps it); kept when every reason is a
    /// keep rule; nil without reasons.
    static func of(_ reasons: [InUseReason]) -> HoldKind? {
        guard !reasons.isEmpty else { return nil }
        return reasons.contains { of($0) == .inUse } ? .inUse : .kept
    }

    var tag: CleanableTag { self == .inUse ? .inUse : .kept }
    /// "in use", "kept": the word VoiceOver reads after the size.
    var spoken: String { self == .inUse ? "in use" : "kept" }
    /// The detail panel line under the size when nothing in the item can be cleaned.
    var nothingToCleanLine: String {
        self == .inUse ? "In use, nothing to clean here" : "Kept, nothing to clean here"
    }
}

/// How an item will be removed, as the clean planner decides it.
enum RemovalMethod: Equatable, Sendable {
    /// The tool's own cleanup command; nil when the rule names no tool.
    case command(tool: String?)
    case trash
    case delete
    /// No step applies right now (no tool installed and no fallback).
    case none
}

/// One Cleanable row: one rule match.
struct CleanableItem: Identifiable, Equatable, Sendable {
    let id: String
    var matched: MatchedItem
    /// Changed within the age limit, but the user chose "Clean anyway" (until the next scan).
    var includedByYou: Bool

    init(_ matched: MatchedItem, includedByYou: Bool = false) {
        self.matched = matched
        self.includedByYou = includedByYou
        id = Self.id(ruleId: matched.result.ruleId, path: matched.result.path)
    }

    static func id(ruleId: String, path: String) -> String { ruleId + "\u{1F}" + path }

    var rule: Rule { matched.rule }
    var category: RuleCategory { matched.rule.category }
    var name: String { matched.rule.name }
    var bytes: Int64 { max(0, matched.result.allocatedSize) }
    /// One path per match today; the sub line and Show in Finder handle several.
    var paths: [String] { [matched.result.path] }

    var inUseReasons: [InUseReason] {
        if case .inUse(let reasons) = matched.inUse { return reasons }
        return []
    }

    var isInUse: Bool { matched.inUse != .free }
    /// In-use items cannot be selected.
    var isSelectable: Bool { !isInUse }

    /// Safe or rebuildable and not in use. Review is never selected by default, and neither is an item the user
    /// included with "Clean anyway": they tick it themselves.
    var isSelectedByDefault: Bool {
        !isInUse && !includedByYou && CleanableList.selectedByDefault(rule.safety)
    }

    /// Held back only because it changed within the age limit: it sits in the kept group and offers "Clean anyway".
    /// Anything else in use (a running app, a process working in the project) keeps the in-use treatment instead.
    var isKeptForAge: Bool {
        guard inUseReasons.count == 1, case .recentlyChanged = inUseReasons[0] else { return false }
        return true
    }

    /// The newest change of the item or its project.
    var newestChange: Date? {
        [matched.result.newestModification, matched.result.projectNewestModification].compactMap { $0 }.max()
    }

    /// "Changed 3 days ago", "Changed yesterday", "Changed today", or "Change date unknown".
    func changedText(now: Date, calendar: Calendar = .current) -> String {
        guard let newestChange else { return "Change date unknown" }
        return "Changed " + DateText.age(newestChange, now: now, calendar: calendar)
    }

    /// "Changed 3 days ago, included by you": the sub line of an item the user included, in Cleanable and Review.
    func includedText(now: Date, calendar: Calendar = .current) -> String {
        changedText(now: now, calendar: calendar) + ", included by you"
    }
}

/// The age setting and the "Clean anyway" choices, applied to the last scan's matches without scanning again.
struct AgeLimit: Equatable, Sendable {
    /// SettingsStore.staleDays.
    var days: Int
    /// Ids (`CleanableItem.id`) of items the user chose to clean anyway. Never saved: every new scan clears it.
    var cleanAnyway: Set<String> = []
    var now: Date

    /// `item` with its age reason worked out again for `days`. An item included with "Clean anyway" loses the age
    /// reason and carries an age limit of 0 into Review and the clean, so the checks before cleaning skip only the
    /// age: a running app or a process working in the project still stops it there. An item with any other in-use
    /// reason is never included.
    func apply(to item: MatchedItem) -> (matched: MatchedItem, includedByYou: Bool) {
        var library = item.rule
        library.inUse.staleDays = item.ownStaleDays ?? item.rule.inUse.staleDays
        let limit = ScanSettings.effectiveStaleDays(library, choice: days)
        var reasons: [InUseReason] = []
        if case .inUse(let all) = item.inUse {
            reasons = all.filter { if case .recentlyChanged = $0 { false } else { true } }
        }
        let recent = !item.result.isStale(staleDays: limit, now: now)
        let included = recent && reasons.isEmpty
            && cleanAnyway.contains(CleanableItem.id(ruleId: item.result.ruleId, path: item.result.path))
        if recent && !included {
            // In the in-use checker's order: after apps and processes, before simulator runtimes.
            let at = reasons.firstIndex { reason in
                switch reason {
                case .newestRuntime, .runtimeBooted: true
                default: false
                }
            } ?? reasons.endIndex
            let newest = [item.result.newestModification, item.result.projectNewestModification].compactMap { $0 }.max()
            reasons.insert(.recentlyChanged(days: newest.map(daysSince) ?? -1), at: at)
        }
        var matched = item
        matched.rule.inUse.staleDays = included ? 0 : limit
        matched.inUse = reasons.isEmpty ? .free : .inUse(reasons)
        return (matched, included)
    }

    /// Whole days, as the in-use checker counts them.
    private func daysSince(_ date: Date) -> Int {
        max(0, Int(now.timeIntervalSince(date).rounded()) / 86_400)
    }
}

/// "Recently changed, kept for now": every item held back only by the age limit, at the bottom of Cleanable.
struct KeptGroup: Equatable, Sendable {
    static let title = "Recently changed, kept for now"
    /// Largest first.
    var items: [CleanableItem]

    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    /// "4 items, up to 186.4 GB".
    var summary: String { SizeLabels.cleanableHeader(count: items.count, bytes: bytes) }
    /// What VoiceOver reads for the header: the title, the count and the total.
    var accessibilityLabel: String { "\(Self.title), \(summary)" }
}

/// The state of a row checkbox.
enum CheckState: Sendable, Equatable {
    case checked, mixed, empty
}

/// One Cleanable row: one rule, with every match it found in the last scan. The selection stays per match
/// (`CleanableItem.id`); the row only derives from it.
struct RuleRow: Identifiable, Equatable, Sendable {
    var rule: Rule
    /// Largest first.
    var matches: [CleanableItem]
    /// Set on the row of one item the user included with "Clean anyway": the item has a row of its own in its
    /// category, with "Keep for now".
    var includedItemID: String? = nil

    var id: String { includedItemID ?? rule.id }
    var category: RuleCategory { rule.category }
    var name: String { rule.name }

    var selectableMatches: [CleanableItem] { matches.filter(\.isSelectable) }
    var inUseCount: Int { matches.count - selectableMatches.count }
    /// Every match is in use: the row cannot be selected.
    var isDisabled: Bool { selectableMatches.isEmpty }
    /// What the matches that are not in use hold: what can be cleaned. In-use and kept matches never count.
    var bytes: Int64 { selectableMatches.reduce(0) { $0 + $1.bytes } }
    /// What every match holds on disk, in use or not.
    var diskBytes: Int64 { matches.reduce(0) { $0 + $1.bytes } }
    /// The row's size: what can be cleaned, or, when nothing can, the real size on disk (shown in text2).
    var shownBytes: Int64 { isDisabled ? diskBytes : bytes }
    var paths: [String] { matches.flatMap(\.paths) }

    /// Set when nothing in the row can be cleaned: in use, or kept.
    var hold: HoldKind? {
        guard isDisabled else { return nil }
        return HoldKind.of(matches.flatMap(\.inUseReasons)) ?? .inUse
    }

    /// The first reason of the row's hold kind ("Claude is open", "Newest iOS runtime (27.2)").
    var holdReason: String? {
        guard let hold else { return nil }
        let reasons = matches.flatMap(\.inUseReasons)
        return (reasons.first { HoldKind.of($0) == hold } ?? reasons.first)?.plainText
            ?? (hold == .inUse ? "In use" : "Kept")
    }

    /// The detail panel line under the size: "Kept, nothing to clean here", "In use, nothing to clean here", or, when
    /// only part can be cleaned, "Up to 4.4 GB can be cleaned". Nil when all of it can.
    var detailLine: String? {
        if let hold { return hold.nothingToCleanLine }
        return bytes < diskBytes ? SizeLabels.canBeCleaned(bytes) : nil
    }

    var tag: CleanableTag {
        if let hold { return hold.tag }
        switch rule.safety {
        case .safe: return .safe
        case .rebuildable: return .rebuildable
        case .review, .never: return .reviewFirst
        }
    }

    /// "~/.npm/_cacache", "18 folders in ~/Desktop", plus ", 9 in use" when some but not all are in use.
    /// An included item's row: "Changed 3 days ago, included by you".
    func subLine(home: String = PathDisplay.home, now: Date = Date()) -> String {
        if includedItemID != nil, let item = matches.first { return item.includedText(now: now) }
        let base = CleanableList.subLine(paths, kinds: matches.map(\.matched.result.kind), home: home)
        guard inUseCount > 0, !isDisabled else { return base }
        return "\(base), \(inUseCount) in use"
    }

    func checkState(_ selection: Set<String>) -> CheckState {
        let selectable = selectableMatches
        let selected = selectable.filter { selection.contains($0.id) }.count
        if selectable.isEmpty || selected == 0 { return .empty }
        return selected == selectable.count ? .checked : .mixed
    }

    /// Bytes of the selected matches that are not in use.
    func selectedBytes(_ selection: Set<String>) -> Int64 {
        selectableMatches.filter { selection.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }

    /// Checked or mixed: clears every match. Empty: selects every selectable match.
    func toggled(_ selection: Set<String>) -> Set<String> {
        var result = selection
        if checkState(selection) == .empty {
            result.formUnion(selectableMatches.map(\.id))
        } else {
            result.subtract(matches.map(\.id))
        }
        return result
    }
}

/// A category with its rows, for By category.
struct CleanableGroup: Identifiable, Equatable, Sendable {
    var category: RuleCategory
    var rows: [RuleRow]

    var id: RuleCategory { category }
    /// What the group's rows can clean; in-use and kept rows add nothing.
    var bytes: Int64 { rows.reduce(0) { $0 + $1.bytes } }
    /// The header's size: the cleanable total, or nil when nothing in the group can be cleaned (the name alone).
    var headerSize: String? { bytes > 0 ? ByteSize(bytes).text : nil }
    var name: String { category.displayName }
    var icon: IconName { category.icon }
}

/// The pure logic of the Cleanable screen.
enum CleanableList {
    /// Every match except rules marked never, largest first. With `age`, the age setting and the "Clean anyway"
    /// choices as they are now, instead of as the scan saw them.
    static func items(from matches: [MatchedItem], age: AgeLimit? = nil) -> [CleanableItem] {
        var seen = Set<String>()
        return matches
            .filter { $0.rule.safety != .never }
            .map { match in
                guard let age else { return CleanableItem(match) }
                let applied = age.apply(to: match)
                return CleanableItem(applied.matched, includedByYou: applied.includedByYou)
            }
            .filter { seen.insert($0.id).inserted }
            .sorted(by: largestFirst)
    }

    /// One row per rule, largest first (by the size of the matches not in use). Items kept for their age are left
    /// out (they are in the kept group); each item the user included has a row of its own.
    static func rows(_ items: [CleanableItem]) -> [RuleRow] {
        let listed = items.filter { !$0.isKeptForAge }
        let included = listed.filter(\.includedByYou).map { RuleRow(rule: $0.rule, matches: [$0], includedItemID: $0.id) }
        let grouped = Dictionary(grouping: listed.filter { !$0.includedByYou }, by: \.rule.id)
            .compactMap { _, matches in
                matches.first.map { RuleRow(rule: $0.rule, matches: matches.sorted(by: largestFirst)) }
            }
        return (grouped + included).sorted(by: largestFirst)
    }

    /// Rows with something to clean.
    static func cleanableRows(_ rows: [RuleRow]) -> [RuleRow] { rows.filter { !$0.isDisabled } }

    /// The screen header: "<n> items, up to <size>", counting only rows with something to clean, or "Nothing to
    /// clean right now".
    static func header(_ rows: [RuleRow]) -> String {
        let cleanable = cleanableRows(rows)
        guard !cleanable.isEmpty else { return EdgeStates.nothingToCleanNow }
        return SizeLabels.cleanableHeader(count: cleanable.count, bytes: cleanable.reduce(0) { $0 + $1.bytes })
    }

    /// The kept group: items held back only by the age limit, largest first.
    static func kept(_ items: [CleanableItem]) -> KeptGroup {
        KeptGroup(items: items.filter(\.isKeptForAge))
    }

    /// By category: groups largest first, rows largest first.
    static func groups(_ rows: [RuleRow]) -> [CleanableGroup] {
        Dictionary(grouping: rows, by: \.category)
            .map { CleanableGroup(category: $0.key, rows: $0.value.sorted(by: largestFirst)) }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.category.rawValue < $1.category.rawValue }
    }

    /// By size: one flat list, largest first.
    static func bySize(_ rows: [RuleRow]) -> [RuleRow] {
        rows.sorted(by: largestFirst)
    }

    fileprivate static func largestFirst(_ a: RuleRow, _ b: RuleRow) -> Bool {
        a.bytes != b.bytes ? a.bytes > b.bytes : a.id < b.id
    }

    fileprivate static func largestFirst(_ a: CleanableItem, _ b: CleanableItem) -> Bool {
        a.bytes != b.bytes ? a.bytes > b.bytes : a.id < b.id
    }

    static func defaultSelection(_ items: [CleanableItem]) -> Set<String> {
        Set(items.filter(\.isSelectedByDefault).map(\.id))
    }

    /// Safe and rebuildable rules are selected by default once free; review rules are ticked one by one.
    static func selectedByDefault(_ safety: SafetyLevel) -> Bool {
        safety == .safe || safety == .rebuildable
    }

    /// What Review plans: the selected matches that are not in use, never a `never` rule, in scan order.
    static func selectedForReview(_ matches: [MatchedItem], selection: Set<String>) -> [SelectedItem] {
        matches
            .filter { $0.rule.safety != .never && $0.inUse == .free
                && selection.contains(CleanableItem.id(ruleId: $0.result.ruleId, path: $0.result.path)) }
            .map { SelectedItem(result: $0.result, rule: $0.rule) }
    }

    // MARK: Bulk selection

    /// Select all: adds every safe or rebuildable match that is not in use. Review items are ticked one by one,
    /// never in bulk (docs/04), so they are never added here; ones already ticked stay ticked.
    static func selectAll(_ items: [CleanableItem], _ selection: Set<String>) -> Set<String> {
        selection.union(defaultSelection(items))
    }

    /// Select all would change nothing.
    static func canSelectAll(_ items: [CleanableItem], _ selection: Set<String>) -> Bool {
        !defaultSelection(items).isSubset(of: selection)
    }

    /// Deselect all clears everything, review items included; it changes nothing when nothing of these items is
    /// selected.
    static func canDeselectAll(_ items: [CleanableItem], _ selection: Set<String>) -> Bool {
        items.contains { selection.contains($0.id) }
    }

    /// Rows of review-level rules that can be ticked: the note "Review first items are ticked one by one" shows.
    static func hasReviewRows(_ rows: [RuleRow]) -> Bool {
        rows.contains { $0.rule.safety == .review && !$0.isDisabled }
    }

    /// Clean only this: exactly the row's ticked parts, folders or files ticked in the detail panel included. With
    /// nothing of the row ticked, all its selectable matches, review-level ones included (the user picked this row).
    static func onlyThis(_ row: RuleRow, selection: Set<String> = []) -> Set<String> {
        let all = Set(row.selectableMatches.map(\.id))
        let ticked = all.intersection(selection)
        return ticked.isEmpty ? all : ticked
    }


    /// One path: the path shortened with ~. Several: "3 folders in ~/Projects", or "3 folders" when the deepest
    /// common parent is / or ~ ("files" when every one is a file, "items" when mixed).
    static func subLine(_ paths: [String], kinds: [MatchItemKind?] = [], home: String = PathDisplay.home) -> String {
        guard paths.count > 1 else { return paths.first.map { PathDisplay.abbreviated($0, home: home) } ?? "" }
        let parent = commonParent(paths)
        let counted = CountedItems.text(paths.count, kinds: kinds)
        if parent == "/" || parent == home { return counted }
        return "\(counted) in \(PathDisplay.abbreviated(parent, home: home))"
    }

    /// The full path, or up to 10 paths and "and <n> more".
    static func tooltip(_ paths: [String]) -> String {
        guard paths.count > 10 else { return paths.joined(separator: "\n") }
        return (paths.prefix(10) + ["and \(paths.count - 10) more"]).joined(separator: "\n")
    }

    /// The deepest folder that holds every path; for a single path, the path itself.
    fileprivate static func commonParent(_ paths: [String]) -> String {
        guard let first = paths.first else { return "/" }
        if paths.count == 1 { return first }
        var common = first.split(separator: "/").map(String.init)
        for path in paths.dropFirst() {
            let parts = path.split(separator: "/").map(String.init)
            var count = 0
            while count < min(common.count, parts.count), common[count] == parts[count] { count += 1 }
            common = Array(common.prefix(count))
        }
        // A path that is itself the common prefix of another still has its parent as the holder.
        if paths.contains("/" + common.joined(separator: "/")) { common = Array(common.dropLast()) }
        return "/" + common.joined(separator: "/")
    }

    /// What Show in Finder reveals: the path, or the common parent of several.
    static func revealPath(_ paths: [String]) -> String {
        paths.count == 1 ? paths[0] : commonParent(paths)
    }

    // MARK: Removal

    /// The first step that applies, in the planner's order: a tool command when the tool is installed, the Trash,
    /// a direct delete for rebuildable items only.
    static func removal(for rule: Rule, toolAvailable: (String) -> Bool) -> RemovalMethod {
        for step in rule.action.steps {
            switch step {
            case .command(let command):
                guard let tool = command.run.first else { return .command(tool: nil) }
                if toolAvailable(tool) { return .command(tool: tool) }
            case .trash:
                return .trash
            case .delete:
                if rule.safety == .rebuildable { return .delete }
            case .none:
                continue
            }
        }
        return .none
    }

    /// The tool of a command step that was passed over because it is not installed, when the Trash or a direct
    /// delete takes its place. Nil when a command runs, or the rule names no command.
    static func missingTool(for rule: Rule, toolAvailable: (String) -> Bool) -> String? {
        var missing: String?
        for step in rule.action.steps {
            switch step {
            case .command(let command):
                guard let tool = command.run.first else { return nil }
                if toolAvailable(tool) { return nil }
                missing = missing ?? (tool as NSString).lastPathComponent
            case .trash:
                return missing
            case .delete:
                if rule.safety == .rebuildable { return missing }
            case .none:
                continue
            }
        }
        return nil
    }

    /// The item detail's How it is removed. A missing tool is named: "<tool> is not installed, so it is moved to the
    /// Trash instead." or "... deleted directly instead."
    static func removalSentence(_ method: RemovalMethod, missingTool: String? = nil) -> String {
        switch method {
        case .command(let tool):
            let name = tool ?? "the tool"
            return "Cleaned by \(name) itself, the way \(name) recommends."
        case .trash:
            if let missingTool { return "\(missingTool) is not installed, so it is moved to the Trash instead." }
            return "Moved to the Trash, so you can put it back."
        case .delete:
            if let missingTool { return "\(missingTool) is not installed, so it is deleted directly instead." }
            return "Removed directly, since millions of small files would make emptying the Trash very slow."
        case .none:
            return "No safe way to remove this right now."
        }
    }

    /// The sentence for a rule as the planner would remove it now.
    static func removalSentence(for rule: Rule, toolAvailable: (String) -> Bool) -> String {
        removalSentence(removal(for: rule, toolAvailable: toolAvailable),
                        missingTool: missingTool(for: rule, toolAvailable: toolAvailable))
    }
}

/// The Cleanable selection, and the one "Clean only this" replaced, so Back from Review can put it back.
struct CleanableSelection: Equatable, Sendable {
    var ids: Set<String> = []
    /// Set while Review shows a "Clean only this" plan.
    private(set) var beforeCleanOnly: Set<String>?

    /// Replaces the selection with the row's ticked matches (all its selectable ones when none is ticked),
    /// remembering what was selected. A second "Clean only this" goes by the selection saved by the first.
    mutating func cleanOnly(_ row: RuleRow) {
        if beforeCleanOnly == nil { beforeCleanOnly = ids }
        ids = CleanableList.onlyThis(row, selection: beforeCleanOnly ?? ids)
    }

    /// What the user ticked themselves among the selected ids: all of them, or after "Clean only this" only those that
    /// were ticked before it. Review first items carry over to Review ticked only from here, so "Clean only this" on
    /// an item with nothing ticked never ticks its Review first parts for the user.
    var explicitTicks: Set<String> { beforeCleanOnly.map { $0.intersection(ids) } ?? ids }

    /// Back from Review: the selection as it was before "Clean only this", if that is how Review opened.
    mutating func restore() {
        if let before = beforeCleanOnly { ids = before }
        beforeCleanOnly = nil
    }

    /// A new scan: the defaults, nothing to restore.
    mutating func reset(_ defaults: Set<String>) {
        ids = defaults
        beforeCleanOnly = nil
    }
}

/// How a row that gathers several items counts them (Cleanable, Review, History): "<n> folders" when every item is a
/// folder, "<n> files" when every item is a file, "<n> items" when they are mixed. An unknown kind (history written
/// before kinds were stored) counts as a folder, as it was shown before.
enum CountedItems {
    static func text(_ count: Int, kinds: [MatchItemKind?]) -> String {
        let known = kinds.map { $0 ?? .folder }
        if !known.isEmpty && known.allSatisfy({ $0 == .file }) { return "\(count) files" }
        if known.contains(.file) && known.contains(.folder) { return "\(count) items" }
        return "\(count) folders"
    }

    /// " (3 folders)" after a name, or "" for a single item.
    static func suffix(_ kinds: [MatchItemKind?]) -> String {
        kinds.count > 1 ? " (\(text(kinds.count, kinds: kinds)))" : ""
    }
}

/// Which running apps "Quit <app>" asks to quit: those with one of the rule's bundle ids. The display name counts only
/// when the rule lists no bundle ids, so an unrelated app with the same name is never asked to quit.
enum RunningAppMatch {
    static func matching<T>(_ apps: [(bundleId: String?, name: String?, app: T)], named name: String,
                            bundleIds: [String]) -> [T] {
        if bundleIds.isEmpty { return apps.filter { $0.name == name }.map(\.app) }
        let inUse = InUse(bundleIds: bundleIds)  // the same matching as the in-use check, ".*" wildcards included
        return apps.filter { app in app.bundleId.map(inUse.matchesBundleId) ?? false }.map(\.app)
    }
}
