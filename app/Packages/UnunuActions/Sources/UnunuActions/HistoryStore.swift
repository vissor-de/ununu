// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin
import Foundation

/// The history of cleans, in `history.json`: `{ "schemaVersion": 1, "entries": [...] }`, newest entry first, at most
/// 200 entries, ISO 8601 dates.
///
/// Paths and sizes stay on this Mac. Nothing in the history is ever sent anywhere.
///
/// The folder is created with mode 0700 on the first write, the file is written atomically (a temporary file in the
/// same folder, then rename) with mode 0600. A file that cannot be decoded (corrupt, or another schema version) is
/// renamed to `history-unreadable-<yyyy-MM-dd-HHmm>.json` in the same folder, never deleted, and a fresh history
/// starts.
public struct HistoryStore: Sendable {
    public let directory: URL

    public static let fileName = "history.json"
    public static let schemaVersion = 1
    public static let maxEntries = 200

    public init(directory: URL) {
        self.directory = directory
    }

    /// ~/Library/Application Support/Ununu.
    public static var standard: HistoryStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: ToolResolver.realHome + "/Library/Application Support")
        return HistoryStore(directory: support.appendingPathComponent("Ununu", isDirectory: true))
    }

    public var fileURL: URL { directory.appendingPathComponent(Self.fileName) }

    // MARK: Reading

    /// Newest first. A missing file gives []; an unreadable one is set aside and gives [].
    public func load() -> [HistoryEntry] {
        loadChecked().entries
    }

    /// Like `load`, and says where an unreadable history.json was kept, when this read set it aside.
    public func loadChecked(now: Date = Date()) -> (entries: [HistoryEntry], setAside: URL?) {
        (try? read(now: now)) ?? ([], nil)
    }

    /// Like `load`, but a file that exists and cannot be read throws, so a write never replaces history it could not
    /// read.
    fileprivate func loadForWriting() throws -> [HistoryEntry] {
        try read(now: Date()).entries
    }

    private func read(now: Date) throws -> (entries: [HistoryEntry], setAside: URL?) {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ([], nil)
        }
        struct Header: Decodable { var schemaVersion: Int? }
        guard let header = try? Self.decoder.decode(Header.self, from: data), header.schemaVersion == Self.schemaVersion,
              let file = try? Self.decoder.decode(HistoryFile.self, from: data) else {
            return ([], try setAside(now: now))
        }
        return (file.entries, nil)
    }

    /// "history-unreadable-2026-12-05-1420.json", local time.
    public static func unreadableName(_ date: Date, attempt: Int = 0, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "history-unreadable-\(formatter.string(from: date))\(attempt == 0 ? "" : "-\(attempt)").json"
    }

    /// Renames the current file to history-unreadable-<yyyy-MM-dd-HHmm>.json in the same folder, never over an
    /// existing file (a second one in the same minute gets "-1", "-2" and so on). Never deletes.
    private func setAside(now: Date) throws -> URL {
        for attempt in 0..<100 {
            let target = directory.appendingPathComponent(Self.unreadableName(now, attempt: attempt))
            if renamex_np(fileURL.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            if errno != EEXIST { throw HistoryStoreError.writeFailed("could not set aside \(Self.fileName): \(String(cString: strerror(errno)))") }
        }
        throw HistoryStoreError.writeFailed("could not set aside \(Self.fileName)")
    }

    // MARK: Writing

    public func append(_ entry: HistoryEntry) throws {
        try withLock { try appendLocked(entry) }
    }

    private func appendLocked(_ entry: HistoryEntry) throws {
        var entries = try loadForWriting()
        entries.insert(entry, at: 0)
        if entries.count > Self.maxEntries { entries.removeLast(entries.count - Self.maxEntries) }
        try write(entries)
    }

    /// Settings > General "Clear history": deletes history.json and every history-unreadable-*.json in the folder.
    /// Nothing else in the folder is touched, and items in the Trash stay there. Returns how many files went.
    @discardableResult
    public func clear() throws -> Int {
        try withLock { try clearLocked() }
    }

    private func clearLocked() throws -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return 0 }
        var removed = 0
        for name in names where Self.isHistoryFile(name) {
            try fm.removeItem(at: directory.appendingPathComponent(name))
            removed += 1
        }
        return removed
    }

    /// history.json, or a set-aside history-unreadable-<…>.json.
    public static func isHistoryFile(_ name: String) -> Bool {
        name == fileName || (name.hasPrefix("history-unreadable-") && name.hasSuffix(".json"))
    }

    /// Replaces the entry with the same id.
    public func update(_ entry: HistoryEntry) throws {
        try withLock { try updateLocked(entry) }
    }

    fileprivate func updateLocked(_ entry: HistoryEntry) throws {
        var entries = try loadForWriting()
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { throw HistoryStoreError.entryNotFound }
        entries[index] = entry
        try write(entries)
    }

    /// Every change to the history (append, update, Put back, clear) holds an exclusive flock(2) on
    /// `.history.lock` in the history folder for the whole read, change and write, so two writers in this process or
    /// in another one (the command-line tool) never lose each other's entries. Not re-entrant: the locked bodies call
    /// only the `…Locked` variants.
    func withLock<T>(_ body: () throws -> T) throws -> T {
        try createDirectoryIfNeeded()
        let path = directory.appendingPathComponent(Self.lockName).path
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw HistoryStoreError.writeFailed("\(path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { throw HistoryStoreError.writeFailed("could not lock the history: \(String(cString: strerror(errno)))") }
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    public static let lockName = ".history.lock"

    private func createDirectoryIfNeeded() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    func write(_ entries: [HistoryEntry]) throws {
        try createDirectoryIfNeeded()
        let data = try Self.encoder.encode(HistoryFile(schemaVersion: Self.schemaVersion, entries: entries))

        let temp = directory.appendingPathComponent(".history-\(UUID().uuidString).tmp").path
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw HistoryStoreError.writeFailed("\(temp): \(String(cString: strerror(errno)))") }
        var failure: String?
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }  // empty data: nothing to write
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, base + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failure = String(cString: strerror(errno))
                    return
                }
                offset += written
            }
        }
        if failure == nil && fsync(fd) != 0 { failure = String(cString: strerror(errno)) }
        fchmod(fd, 0o600)
        close(fd)
        if failure == nil && rename(temp, fileURL.path) != 0 { failure = String(cString: strerror(errno)) }
        if let failure {
            unlink(temp)
            throw HistoryStoreError.writeFailed(failure)
        }
    }

    // MARK: Coding

    private struct HistoryFile: Codable {
        var schemaVersion: Int
        var entries: [HistoryEntry]
    }

    fileprivate static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(isoFormatter.string(from: date))
        }
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = isoFormatter.date(from: text) ?? ISO8601DateFormatter().date(from: text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not an ISO 8601 date: \(text)"))
        }
        return decoder
    }

    /// ISO 8601 with milliseconds. Foundation's date formatters are thread-safe once configured, and this one is
    /// never changed after it is made, so sharing it is safe; the type is just not marked Sendable.
    nonisolated(unsafe) static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

public enum HistoryStoreError: Error, Equatable {
    case entryNotFound
    case writeFailed(String)
}

// MARK: - Put back

public enum PutBackError: Error, Equatable {
    case notTrashed
    case alreadyRestored
    /// Emptied from the Trash right after the clean: gone for good.
    case emptiedFromTrash
    case missingFromTrash
    case originalPathTaken
    case originalFolderMissing
    case moveFailed(String)
    /// No entry or item with these ids in the history.
    case notInHistory
}

extension HistoryStore {
    /// Moves a trashed item back to where it was, then records `restoredAt`. Never overwrites anything: the item must
    /// still be in the Trash (not a symlink), its original path must be free and the original folder must exist.
    ///
    /// Runs under the history lock. If the history cannot be saved after the move, the item is moved back into the
    /// Trash (where the history still says it is) and the error is thrown, so History never offers Put back for an
    /// item that is no longer in the Trash. Both moves refuse a symlink anywhere on either path (RENAME_NOFOLLOW_ANY).
    public func putBack(itemId: UUID, in entryId: UUID) throws -> HistoryEntry {
        try withLock { try putBackLocked(itemId: itemId, in: entryId) }
    }

    private func putBackLocked(itemId: UUID, in entryId: UUID) throws -> HistoryEntry {
        let entries = try loadForWriting()
        guard var entry = entries.first(where: { $0.id == entryId }),
              let index = entry.items.firstIndex(where: { $0.id == itemId }) else { throw PutBackError.notInHistory }
        let item = entry.items[index]
        if item.restoredAt != nil { throw PutBackError.alreadyRestored }
        if item.emptiedFromTrash { throw PutBackError.emptiedFromTrash }
        guard case .trashed = item.outcome, let trashPath = item.trashPath, item.canPutBack else { throw PutBackError.notTrashed }

        var info = stat()
        guard lstat(trashPath, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { throw PutBackError.missingFromTrash }
        if lstat(item.path, &info) == 0 { throw PutBackError.originalPathTaken }
        let parent = (item.path as NSString).deletingLastPathComponent
        guard lstat(parent, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw PutBackError.originalFolderMissing }

        // RENAME_EXCL: fails instead of replacing anything that appeared at the original path meanwhile.
        let flags = UInt32(RENAME_EXCL) | UInt32(RENAME_NOFOLLOW_ANY)
        if renamex_np(trashPath, item.path, flags) != 0 {
            let code = errno
            if code == EEXIST { throw PutBackError.originalPathTaken }
            throw PutBackError.moveFailed(String(cString: strerror(code)))
        }
        entry.items[index].restoredAt = HistoryEntry.storable(Date())
        do {
            try updateLocked(entry)
        } catch {
            // Back into the Trash: History stays true. Only if that fails too is the item left at its old place, and
            // the history error says so ("went back, but History could not be updated").
            guard renamex_np(item.path, trashPath, flags) == 0 else { throw error }
            throw PutBackError.moveFailed("History could not be saved")
        }
        return entry
    }
}
