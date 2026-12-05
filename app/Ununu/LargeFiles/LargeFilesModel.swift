// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UniformTypeIdentifiers
import UnunuScan

/// The size choice of the Large view, left of the segmented control. Default 500 MB, kept in SettingsStore.
enum LargeFilesSize: Int64, CaseIterable, Hashable, Sendable {
    case over100MB = 100_000_000
    case over500MB = 500_000_000
    case over1GB = 1_000_000_000

    static let `default`: LargeFilesSize = .over500MB

    var bytes: Int64 { rawValue }
    /// "500 MB"; "1 GB" without a decimal, as the menu reads.
    var sizeText: String {
        switch self {
        case .over100MB: "100 MB"
        case .over500MB: "500 MB"
        case .over1GB: "1 GB"
        }
    }
    /// "Over 500 MB".
    var title: String { "Over \(sizeText)" }
}

/// The two lists of Large files (design/source/Large.html).
enum LargeFilesView: String, CaseIterable, Hashable, Sendable {
    /// Files over the chosen size.
    case large
    case notOpenedInAYear

    var title: String {
        switch self {
        case .large: "Large"
        case .notOpenedInAYear: "Not opened in a year"
        }
    }

    func subText(_ size: LargeFilesSize) -> String {
        switch self {
        case .large: "Your own files over \(size.sizeText). Ununu only shows them and never selects them for you."
        case .notOpenedInAYear:
            "Your own files over 100 MB that you have not opened in a year. Ununu only shows them and never selects them for you."
        }
    }

    func emptyText(_ size: LargeFilesSize) -> String {
        switch self {
        case .large: "No files over \(size.sizeText) in your home folder."
        case .notOpenedInAYear: "Nothing over 100 MB that you have not opened in a year."
        }
    }
}

/// Pure logic of Large files: which files each view shows, the totals, and the row texts and icons.
enum LargeFilesModel {
    /// The old-file floor, also the finder's threshold.
    fileprivate static let oldFileFloorBytes: Int64 = LargeFileFinder.defaultMinimumBytes
    fileprivate static let notOpenedDays = 365

    fileprivate static let discExtensions: Set<String> = ["iso", "dmg", "img"]
    fileprivate static let virtualMachineExtensions: Set<String> = ["vhdx", "vmdk", "qcow2", "utm", "pvm"]
    fileprivate static let archiveExtensions: Set<String> = ["zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst"]

    // MARK: Views

    /// The files of `view`, largest first, leaving out anything at or below a rule match (`matchPaths`), which
    /// belongs to Cleanable.
    /// `size` applies to the Large view only; Not opened in a year keeps its 100 MB floor.
    static func files(_ all: [LargeFile], view: LargeFilesView, size: LargeFilesSize = .default,
                      matchPaths: Set<String> = [], now: Date) -> [LargeFile] {
        all.filter { file in
            guard !isUnderMatch(file.path, matchPaths) else { return false }
            switch view {
            case .large:
                return file.allocatedSize >= size.bytes
            case .notOpenedInAYear:
                return file.allocatedSize >= oldFileFloorBytes && notUsedInAYear(file.lastUse, now: now)
            }
        }
        .sorted { $0.allocatedSize != $1.allocatedSize ? $0.allocatedSize > $1.allocatedSize : $0.path < $1.path }
    }

    /// The open date, else the newest fallback date, is over 365 days ago. A file with no date at all is left out.
    static func notUsedInAYear(_ lastUse: LastUse?, now: Date) -> Bool {
        guard let lastUse else { return false }
        return now.timeIntervalSince(lastUse.date) > Double(notOpenedDays) * 86_400
    }

    static func isUnderMatch(_ path: String, _ matchPaths: Set<String>) -> Bool {
        guard !matchPaths.isEmpty else { return false }
        var current = path
        while current.count > 1 {
            if matchPaths.contains(current) { return true }
            current = (current as NSString).deletingLastPathComponent
        }
        return false
    }

    static func total(_ files: [LargeFile]) -> Int64 {
        files.reduce(0) { $0 + $1.allocatedSize }
    }

    /// "in 1 file", "in 7 files".
    static func countText(_ count: Int) -> String {
        "in \(count) \(count == 1 ? "file" : "files")"
    }

    // MARK: Rows

    /// The when column: "Opened 8 months ago", "Added 2 years ago" (added or creation date) or "Changed 14 months
    /// ago" (modification date). Empty when no date could be read.
    static func whenText(_ lastUse: LastUse?, now: Date, calendar: Calendar = .current) -> String {
        guard let lastUse else { return "" }
        let label = switch lastUse.source {
        case .opened: "Opened"
        case .added, .created: "Added"
        case .changed: "Changed"
        }
        return label + " " + DateText.age(lastUse.date, now: now, calendar: calendar)
    }

    /// The folder the file is in, shortened with ~ ("~/Movies/Renders").
    static func folderText(_ path: String, home: String = PathDisplay.home) -> String {
        PathDisplay.abbreviated((path as NSString).deletingLastPathComponent, home: home)
    }

    /// The icon tile by type: video movie, audio music, images photo, .iso .dmg .img disc, archives file-zip,
    /// virtual machine disks and bundles device-desktop, anything else file.
    static func icon(for file: LargeFile) -> IconName {
        let ext = (file.name as NSString).pathExtension.lowercased()
        if virtualMachineExtensions.contains(ext) { return .deviceDesktop }
        if discExtensions.contains(ext) { return .disc }
        if let identifier = file.contentType, let type = UTType(identifier) {
            if type.conforms(to: .movie) || type.conforms(to: .video) { return .movie }
            if type.conforms(to: .audio) { return .music }
            if type.conforms(to: .image) { return .photo }
            if type.conforms(to: .archive) && ext != "bin" { return .fileZip }
        } else if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .movie) || type.conforms(to: .video) { return .movie }
            if type.conforms(to: .audio) { return .music }
            if type.conforms(to: .image) { return .photo }
            // .bin reads as MacBinary; on a Mac today it is almost always raw data.
            if type.conforms(to: .archive) && ext != "bin" { return .fileZip }
        }
        if archiveExtensions.contains(ext) { return .fileZip }
        return .file
    }
}
