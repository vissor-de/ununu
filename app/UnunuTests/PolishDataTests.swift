// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import Testing
import UnunuActions
import UnunuRules
import UnunuScan

// Step 26b: one free-space figure, the Large files size choice, clearing history, copy, Space map names, and
// StaleTracker. Nothing here reads the real disk or touches the real history.

private let gb: Int64 = 1_000_000_000

private func capacity(free: Int64, available: Int64? = nil, total: Int64 = 500 * gb) -> VolumeCapacity {
    VolumeCapacity(path: "/t", mountPoint: "/t", volumeName: "T", fileSystem: "apfs", totalBytes: total,
                   availableBytes: available ?? free, availableForImportantUsageBytes: free,
                   availableForOpportunisticUsageBytes: free, readAt: Date())
}

/// Counts reads; the value it returns can change.
private final class FakeVolume: @unchecked Sendable {
    private let lock = NSLock()
    private var _reads = 0
    private var _free: Int64

    init(free: Int64) { _free = free }

    var reads: Int { lock.withLock { _reads } }
    func set(free: Int64) { lock.withLock { _free = free } }

    func read() -> VolumeCapacity {
        lock.withLock {
            _reads += 1
            return capacity(free: _free)
        }
    }
}

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ununu-26b-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// MARK: Free space

@Suite struct FreeSpaceFigureTests {
    @Test func roundsDownLikeFinderNeverUp() {
        let free = FreeSpace(freeBytes: 83_299_999_999, totalBytes: 494_384_795_648)
        #expect(free.freeText == "83.2 GB")
        #expect(free.summary == "83.2 GB free of 494.3 GB")  // the total truncates too
        #expect(FreeSpace(freeBytes: 999_999_999, totalBytes: gb).freeText == "999 MB")
        #expect(FreeSpace(freeBytes: -5, totalBytes: gb).freeBytes == 0)
        // Finder's figure is the important-usage one, not the strictly free one.
        let space = FreeSpace(capacity(free: 90 * gb, available: 60 * gb))
        #expect(space.freeBytes == 90 * gb)
    }

    @Test func liveFreeTileOnTheMapRoundsDown() {
        #expect(EdgeStates.roundedDown(83_299_999_999) == 83_200_000_000)
    }
}

@Suite struct FreeSpaceMonitorTests {
    @Test @MainActor func readsAfterEachAction() async {
        let volume = FakeVolume(free: 80 * gb)
        let monitor = FreeSpaceMonitor(interval: .seconds(3_600)) { volume.read() }
        let triggers: [FreeSpaceMonitor.Trigger] = [.clean, .putBack, .largeFileTrashed, .scan, .launch]
        for (index, trigger) in triggers.enumerated() {
            await monitor.refresh(after: trigger)
            #expect(monitor.lastTrigger == trigger)
            #expect(volume.reads == index + 1)
        }
        #expect(monitor.freeBytes == 80 * gb)
        #expect(!monitor.isPolling)
    }

    @Test @MainActor func onChangeOnlyWhenAFigureChanged() async {
        let volume = FakeVolume(free: 80 * gb)
        let monitor = FreeSpaceMonitor(interval: .seconds(3_600)) { volume.read() }
        var changes: [Int64] = []
        monitor.onChange = { changes.append($0.availableForImportantUsageBytes) }
        await monitor.refresh(after: .launch)
        await monitor.refresh(after: .clean)
        volume.set(free: 82 * gb)
        await monitor.refresh(after: .clean)
        #expect(changes == [80 * gb, 82 * gb])
        #expect(monitor.freeSpace?.freeText == "82.0 GB")
    }

    @Test @MainActor func pollsOnlyWhileActive() async throws {
        let volume = FakeVolume(free: 80 * gb)
        let monitor = FreeSpaceMonitor(interval: .milliseconds(20)) { volume.read() }
        #expect(!monitor.isPolling)
        monitor.setActive(true)
        #expect(monitor.isPolling && monitor.isActive)
        // Once at once, then on the interval.
        for _ in 0..<100 where volume.reads < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(volume.reads >= 3)
        #expect(monitor.lastTrigger == .poll || monitor.lastTrigger == .activated)
        monitor.setActive(false)
        // No poll task is left, so nothing reads in the background.
        #expect(!monitor.isPolling && !monitor.isActive)
        let stopped = volume.reads
        // Becoming active again reads at once.
        monitor.setActive(true)
        for _ in 0..<100 where volume.reads == stopped { try await Task.sleep(for: .milliseconds(5)) }
        #expect(volume.reads > stopped)
        monitor.setActive(false)
    }

    @Test @MainActor func aFailedReadKeepsTheLastValue() async {
        let monitor = FreeSpaceMonitor(interval: .seconds(3_600)) { throw VolumeError.notFound }
        await monitor.refresh(after: .scan)
        #expect(monitor.capacity == nil)
    }
}

// MARK: History

@Suite struct HistoryFinderFigureTests {
    private func entry(finder: Bool) -> HistoryEntry {
        HistoryEntry(startedAt: Date(), finishedAt: Date(), cancelled: false,
                     capacityBefore: capacity(free: 90_150_000_000, available: 83_200_000_000),
                     capacityAfter: capacity(free: 118_590_000_000, available: 111_600_000_000),
                     measuredGainBytes: 28_400_000_000, estimatedBytes: 0, items: [], explanations: [],
                     finderFreeBefore: finder ? 90_150_000_000 : nil, finderFreeAfter: finder ? 118_590_000_000 : nil)
    }

    @Test func newEntriesShowFinderFigures() {
        #expect(HistoryModel.measuredLine(entry(finder: true)) == "Free space was 90.1 GB before and 118.5 GB after.")
        // The gain stays the strictly free difference.
        #expect(entry(finder: true).measuredGainBytes == 28_400_000_000)
    }

    @Test func oldEntriesKeepTheirLine() throws {
        // A history.json as older versions wrote it: no finderFree keys and no item kind.
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(directory: folder)
        var written = entry(finder: true)
        written.items = [HistoryItem(ruleId: "nm", ruleName: "Stale node_modules", path: "/x", allocatedSize: 1, method: .delete,
                                     outcome: .deleted, kind: .folder)]
        try store.append(written)
        let data = try Data(contentsOf: store.fileURL)
        var file = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entries = try #require(file["entries"] as? [[String: Any]])
        entries[0]["finderFreeBefore"] = nil
        entries[0]["finderFreeAfter"] = nil
        var items = try #require(entries[0]["items"] as? [[String: Any]])
        #expect(items[0]["kind"] as? String == "folder")
        items[0]["kind"] = nil
        entries[0]["items"] = items
        file["entries"] = entries
        try JSONSerialization.data(withJSONObject: file).write(to: store.fileURL)

        let (loaded, setAside) = store.loadChecked()
        #expect(setAside == nil, "old entries still decode")
        let old = try #require(loaded.first)
        #expect(old.finderFreeBefore == nil && old.finderFreeAfter == nil)
        #expect(old.items.first?.kind == nil)
        #expect(HistoryModel.measuredLine(old) == "Measured on your disk: 83.2 GB free before, 111.6 GB after.")
    }

    @Test func clearingRemovesHistoryAndUnreadableFiles() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(directory: folder)
        try store.append(entry(finder: true))
        for name in ["history-unreadable-2026-12-05-0907.json", "history-unreadable-2026-12-05-0907-1.json", "rules-cache.json"] {
            try Data("{}".utf8).write(to: folder.appendingPathComponent(name))
        }
        #expect(try store.clear() == 3)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left == [HistoryStore.lockName, "rules-cache.json"].sorted(), "only history files go")
        #expect(store.load().isEmpty)
        #expect(try store.clear() == 0)
    }

    @Test @MainActor func controllerClearShowsTheEmptyState() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: "ununu-26b-\(UUID().uuidString)"))
        let store = HistoryStore(directory: folder)
        try store.append(entry(finder: true))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("history-unreadable-2026-12-05-0907.json"))
        let controller = HistoryController(store: store, defaults: defaults)
        #expect(controller.hasHistory)
        await controller.load()
        #expect(controller.entries.count == 1)
        #expect(await controller.clearAll())
        #expect(controller.entries.isEmpty && controller.selected == nil)
        #expect(!controller.hasHistory)
        #expect(controller.notice == nil)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }
}

// MARK: Large files size

@Suite struct LargeFilesSizeSettingTests {
    @Test @MainActor func storedChoice() throws {
        let suite = "ununu-26b-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, home: "/Users/test", folderExists: { _ in false })
        #expect(settings.largeFilesSize == .over500MB)
        settings.largeFilesSize = .over100MB
        #expect(SettingsStore(defaults: defaults, home: "/Users/test", folderExists: { _ in false }).largeFilesSize == .over100MB)
        settings.largeFilesSize = .over1GB
        #expect(SettingsStore(defaults: defaults, home: "/Users/test", folderExists: { _ in false }).largeFilesSize == .over1GB)
        // A value from elsewhere falls back to the default.
        defaults.set(Int64(123), forKey: SettingsStore.Key.largeFilesSize)
        #expect(SettingsStore(defaults: defaults, home: "/Users/test", folderExists: { _ in false }).largeFilesSize == .over500MB)
    }
}

// MARK: Copy

@Suite struct CountedRowTests {
    @Test func foldersFilesOrItems() {
        #expect(CountedItems.text(3, kinds: [.folder, .folder, .folder]) == "3 folders")
        #expect(CountedItems.text(2, kinds: [.file, .file]) == "2 files")
        #expect(CountedItems.text(2, kinds: [.file, .folder]) == "2 items")
        // History from before kinds were stored counts as folders, as it showed before.
        #expect(CountedItems.text(2, kinds: [nil, nil]) == "2 folders")
        #expect(CountedItems.text(2, kinds: [nil, .file]) == "2 items")
        #expect(CountedItems.suffix([.file, .file, .file]) == " (3 files)")
        #expect(CountedItems.suffix([.file]) == "")
    }

    @Test func cleanableSubLine() {
        let paths = ["/Users/test/Downloads/a.dmg", "/Users/test/Downloads/b.dmg"]
        #expect(CleanableList.subLine(paths, kinds: [.file, .file], home: "/Users/test") == "2 files in ~/Downloads")
        #expect(CleanableList.subLine(paths, kinds: [.file, .folder], home: "/Users/test") == "2 items in ~/Downloads")
        #expect(CleanableList.subLine(paths, kinds: [.folder, .folder], home: "/Users/test") == "2 folders in ~/Downloads")
    }

    @Test func historyRows() {
        func item(_ path: String, _ kind: MatchItemKind?) -> HistoryItem {
            HistoryItem(ruleId: "dl", ruleName: "Old installers", path: path, allocatedSize: gb, method: .trash,
                        outcome: .trashed(trashPath: "/t" + path), trashPath: "/t" + path, kind: kind)
        }
        func name(_ items: [HistoryItem]) -> String? {
            let entry = HistoryEntry(startedAt: Date(), finishedAt: Date(), cancelled: false, capacityBefore: capacity(free: gb),
                                     capacityAfter: capacity(free: gb), measuredGainBytes: 0, estimatedBytes: 0, items: items,
                                     explanations: [])
            return HistoryModel.rows(entry, categories: [:], trashExists: { _ in true }).first?.name
        }
        #expect(name([item("/a.dmg", .file), item("/b.dmg", .file)]) == "Old installers (2 files)")
        #expect(name([item("/a", .folder), item("/b.dmg", .file)]) == "Old installers (2 items)")
        #expect(name([item("/a", .folder), item("/b", .folder)]) == "Old installers (2 folders)")
    }

    @Test func doneHint() {
        #expect(DoneModel.oneHint("npm install") == "To get it back: npm install")
        #expect(DoneModel.severalHints == "Some folders come back when you use them again. History shows how.")
    }
}

// MARK: Space map names

@Suite struct SimulatorNameTests {
    @Test func whichFoldersAreRuntimes() {
        #expect(SimulatorNames.isRuntimeFolder("/System/Library/AssetsV2/com_apple_MobileAsset_iOSSimulatorRuntime/abc123.asset"))
        #expect(SimulatorNames.isRuntimeFolder("/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 27.2.simruntime"))
        #expect(SimulatorNames.isRuntimeFolder("/Library/Developer/CoreSimulator/Volumes/iOS_24C100"))
        #expect(!SimulatorNames.isRuntimeFolder("/System/Library/AssetsV2/com_apple_MobileAsset_Font7/abc.asset"))
        #expect(!SimulatorNames.isRuntimeFolder("/Users/me/Library/Developer/CoreSimulator/Devices"))
    }

    @Test func namesFromFixturePlists() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // A MobileAsset runtime: the platform from MobileAssetProperties.
        let asset = folder.appendingPathComponent("com_apple_MobileAsset_iOSSimulatorRuntime/abc.asset", isDirectory: true)
        try FileManager.default.createDirectory(at: asset, withIntermediateDirectories: true)
        let assetPlist: [String: Any] = ["MobileAssetProperties": ["SimulatorVersion": "27.2", "SimulatorPlatform": "com.apple.platform.iphonesimulator",
                                                                   "Build": "24C100"]]
        try PropertyListSerialization.data(fromPropertyList: assetPlist, format: .xml, options: 0)
            .write(to: asset.appendingPathComponent("Info.plist"))
        let info = try #require(SimulatorNames.readInfo(asset.path))
        #expect(SimulatorNames.resolve(asset.path, info: info, runtimes: []) == "iOS 27.2 simulator")

        // A watchOS asset with only a version: the platform comes from the MobileAsset folder.
        let watch = folder.appendingPathComponent("com_apple_MobileAsset_watchOSSimulatorRuntime/def.asset", isDirectory: true)
        try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["MobileAssetProperties": ["SimulatorVersion": "11.0"]],
                                           format: .xml, options: 0).write(to: watch.appendingPathComponent("Info.plist"))
        #expect(SimulatorNames.resolve(watch.path, info: SimulatorNames.readInfo(watch.path), runtimes: []) == "watchOS 11.0 simulator")

        // A runtime bundle: Contents/Info.plist.
        let bundle = folder.appendingPathComponent("CoreSimulator/Profiles/Runtimes/tvOS.simruntime/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "tvOS 27.0", "CFBundleShortVersionString": "27.0.1"],
                                           format: .xml, options: 0).write(to: bundle.appendingPathComponent("Info.plist"))
        let bundlePath = bundle.deletingLastPathComponent().path
        #expect(SimulatorNames.resolve(bundlePath, info: SimulatorNames.readInfo(bundlePath), runtimes: []) == "tvOS 27.0.1 simulator")

        // No plist and no simctl match.
        #expect(SimulatorNames.readInfo(folder.path) == nil)
        #expect(SimulatorNames.resolve("/Library/Developer/CoreSimulator/Volumes/x", info: nil, runtimes: []) == "Simulator runtime")
    }

    @Test func simctlJSON() throws {
        let json = """
        {
          "6C0F2D1E-0000-4000-8000-000000000001": {
            "build": "24C100", "deletable": true, "identifier": "6C0F2D1E-0000-4000-8000-000000000001",
            "kind": "Disk Image", "mountPath": "/Library/Developer/CoreSimulator/Volumes/iOS_24C100",
            "path": "/Library/Developer/CoreSimulator/Images/6C0F2D1E.dmg",
            "platformIdentifier": "com.apple.platform.iphonesimulator",
            "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "sizeBytes": 8000000000,
            "state": "Ready", "version": "27.2"
          },
          "6C0F2D1E-0000-4000-8000-000000000002": {
            "build": "23S200", "path": "/System/Library/AssetsV2/com_apple_MobileAsset_watchOSSimulatorRuntime/f00.asset/AssetData/x.dmg",
            "platformIdentifier": "com.apple.platform.watchsimulator", "version": "11.0"
          },
          "broken": { "version": "1.0" }
        }
        """
        let runtimes = SimulatorNames.parseSimctl(Data(json.utf8))
        #expect(runtimes.map(\.name) == ["iOS 27.2 simulator", "watchOS 11.0 simulator"])
        #expect(SimulatorNames.parseSimctl(Data("not json".utf8)).isEmpty)
        // By mount path, by a path inside the folder, and by the build in the folder's name.
        #expect(SimulatorNames.resolve("/Library/Developer/CoreSimulator/Volumes/iOS_24C100", info: nil, runtimes: runtimes)
                == "iOS 27.2 simulator")
        #expect(SimulatorNames.resolve("/System/Library/AssetsV2/com_apple_MobileAsset_watchOSSimulatorRuntime/f00.asset",
                                       info: nil, runtimes: runtimes) == "watchOS 11.0 simulator")
        #expect(SimulatorNames.match("/Library/Developer/CoreSimulator/Volumes/Copy of iOS_24C100", in: runtimes)?.version == "27.2")
        // A plist that names it wins over simctl.
        #expect(SimulatorNames.resolve("/Library/Developer/CoreSimulator/Volumes/iOS_24C100",
                                       info: ["SimulatorVersion": "26.0", "Platform": "iOS"], runtimes: runtimes) == "iOS 26.0 simulator")
    }

    @Test func duplicateNames() {
        let home = "/Users/me"
        let names = DuplicateNames.disambiguate([
            ("CoreSimulator", "/Users/me/Library/Developer/CoreSimulator"),
            ("CoreSimulator", "/Library/Developer/CoreSimulator"),
            ("Xcode", "/Users/me/Library/Developer/Xcode"),
            ("macOS managed", nil),
        ], home: home)
        #expect(names == ["CoreSimulator (your user)", "CoreSimulator (all users)", "Xcode", "macOS managed"])
        // Owners that do not tell them apart: the parent folder's name.
        let same = DuplicateNames.disambiguate([
            ("Caches", "/Users/me/Library/Caches"),
            ("Caches", "/Users/me/Library/Containers/x/Data/Caches"),
        ], home: home)
        #expect(same == ["Caches (Library)", "Caches (Data)"])
        let other = DuplicateNames.disambiguate([("data", "/opt/a/data"), ("data", "/private/b/data")], home: home)
        #expect(other == ["data (a)", "data (b)"])
    }
}

// MARK: StaleTracker

@Suite struct StaleTrackerTests {
    typealias Screen = StaleTracker.Screen
    private let scanScreens: [Screen] = [.overview, .cleanable, .spaceMap]

    @Test func freshTrackerRefreshesNothing() {
        let tracker = StaleTracker()
        for screen in Screen.allCases { #expect(tracker.refresh(on: screen) == nil) }
        #expect(!tracker.settingsChanged)
    }

    @Test func settingsAndRulesMarkEverythingAndSayWhy() {
        for event in [{ (t: inout StaleTracker) in t.settingsDidChange() }, { (t: inout StaleTracker) in t.rulesUpdated() }] {
            var tracker = StaleTracker()
            event(&tracker)
            #expect(tracker.settingsChanged)
            for screen in scanScreens { #expect(tracker.refresh(on: screen) == .rescan) }
            #expect(tracker.refresh(on: .largeFiles) == .searchAgain)
            #expect(tracker.refresh(on: .history) == nil)
        }
    }

    @Test func diskChangesMarkWithoutSettingsChanged() {
        let events: [(inout StaleTracker) -> Void] = [{ $0.cleanFinished() }, { $0.putBack() }, { $0.accessGranted() }]
        for event in events {
            var tracker = StaleTracker()
            event(&tracker)
            #expect(!tracker.settingsChanged)
            for screen in scanScreens { #expect(tracker.refresh(on: screen) == .rescan) }
            #expect(tracker.refresh(on: .largeFiles) == .searchAgain)
            #expect(tracker.refresh(on: .history) == nil)
        }
    }

    @Test func largeFileTrashedMarksNothing() {
        var tracker = StaleTracker()
        tracker.largeFileTrashed()
        #expect(tracker == StaleTracker())
    }

    @Test func visitsUseUpLargeFilesButTheScanMarkWaitsForTheScan() {
        var tracker = StaleTracker()
        tracker.settingsDidChange()
        #expect(tracker.visit(.largeFiles) == .searchAgain)
        #expect(tracker.visit(.largeFiles) == nil)
        #expect(tracker.visit(.overview) == .rescan)
        // Still stale until a scan starts (it may not have been able to).
        #expect(tracker.visit(.cleanable) == .rescan)
        #expect(tracker.visit(.history) == nil)
        tracker.scanStarted()
        #expect(!tracker.settingsChanged)
        for screen in Screen.allCases { #expect(tracker.visit(screen) == nil) }
    }

    @Test func aScanDoesNotClearLargeFiles() {
        var tracker = StaleTracker()
        tracker.cleanFinished()
        tracker.scanStarted()
        #expect(tracker.refresh(on: .overview) == nil)
        #expect(tracker.refresh(on: .largeFiles) == .searchAgain)
    }
}
