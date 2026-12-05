// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import CRemovefile
import Darwin
import Foundation

/// The two file operations a clean performs. Only CleanExecutor calls them, and only right after the final check.
public protocol FileOperations: Sendable {
    /// Moves the item to the Trash and returns its path there.
    func moveToTrash(_ path: String) throws -> String
    /// Removes a folder (or file) for good, never following symlinks.
    func deleteRecursively(_ path: String) throws
}

public enum FileOperationError: Error, Equatable, CustomStringConvertible {
    case notAFileOrFolder(String)
    case symlink(String)
    case renameFailed(path: String, errno: Int32)
    /// The item was renamed but could not be removed (completely). It is left at `renamedPath`, never hidden.
    case removeFailed(renamedPath: String, errno: Int32)
    case trashFailed(path: String, message: String)

    public var description: String {
        switch self {
        case .notAFileOrFolder(let path): "Not a file or folder: \(path)"
        case .symlink(let path): "A symbolic link, not removed: \(path)"
        case .renameFailed(let path, let code): "Could not prepare \(path) for removal (\(String(cString: strerror(code)))); nothing was removed"
        case .removeFailed(let renamed, let code):
            "Removal stopped part way (\(String(cString: strerror(code)))); what is left is at \(renamed)"
        case .trashFailed(let path, let message): "Could not move \(path) to the Trash: \(message)"
        }
    }
}

/// The real Trash and real deletes.
public struct LiveFileOperations: FileOperations {
    public static let deletingPrefix = ".ununu-deleting-"

    public init() {}

    /// `FileManager.trashItem`. A failure is thrown, never turned into a delete. Right before the move, no folder on
    /// the way may be a symlink (checked with O_NOFOLLOW_ANY), so the item moved is the one the final check saw.
    public func moveToTrash(_ path: String) throws -> String {
        try Self.requireNoSymlinkOnTheWay(path)
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &resulting)
        } catch {
            throw FileOperationError.trashFailed(path: path, message: error.localizedDescription)
        }
        guard let trashed = resulting?.path else {
            throw FileOperationError.trashFailed(path: path, message: "the Trash did not report where the item went")
        }
        return trashed
    }

    public func deleteRecursively(_ path: String) throws {
        try deleteRecursively(path, remove: Self.removeTree)
    }

    /// 1. Open the parent folder with O_NOFOLLOW_ANY: no component of it may be a symlink. 2. lstat the item through
    /// that folder: a folder or regular file, not a symlink. 3. Atomic rename inside that same folder to a hidden
    /// sibling, so a half-removed item never looks like the original. 4. lstat again. 5. removefileat(3) relative to
    /// the folder, which never follows symlinks. Every step after 1 works on the opened folder, never on the path
    /// again, so swapping a folder on the way for a symlink cannot redirect it.
    /// `remove` gets the parent folder's descriptor and the hidden name and returns 0 or an errno; tests inject a
    /// failing one.
    func deleteRecursively(_ path: String, remove: (Int32, String) -> Int32) throws {
        let folder = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let parent = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard parent >= 0 else {
            throw errno == ELOOP ? FileOperationError.symlink(path) : FileOperationError.notAFileOrFolder(path)
        }
        defer { close(parent) }
        try Self.requireFileOrFolder(parent, name, path: path)
        let hidden = Self.deletingPrefix + UUID().uuidString
        guard renameatx_np(parent, name, parent, hidden, UInt32(RENAME_EXCL)) == 0 else {
            throw FileOperationError.renameFailed(path: path, errno: errno)
        }
        let renamed = folder + "/" + hidden
        do {
            try Self.requireFileOrFolder(parent, hidden, path: renamed)
        } catch {
            throw FileOperationError.removeFailed(renamedPath: renamed, errno: EPERM)
        }
        let code = remove(parent, hidden)
        if code != 0 { throw FileOperationError.removeFailed(renamedPath: renamed, errno: code) }
    }

    /// Throws `.symlink` when a component of `path`'s parent folder is a symlink, `.notAFileOrFolder` when the parent
    /// cannot be opened, and checks the item itself with lstat.
    fileprivate static func requireNoSymlinkOnTheWay(_ path: String) throws {
        let parent = open((path as NSString).deletingLastPathComponent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard parent >= 0 else {
            throw errno == ELOOP ? FileOperationError.symlink(path) : FileOperationError.notAFileOrFolder(path)
        }
        defer { close(parent) }
        try requireFileOrFolder(parent, (path as NSString).lastPathComponent, path: path)
    }

    fileprivate static func requireFileOrFolder(_ parent: Int32, _ name: String, path: String) throws {
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw FileOperationError.notAFileOrFolder(path) }
        switch info.st_mode & S_IFMT {
        case S_IFDIR, S_IFREG: return
        case S_IFLNK: throw FileOperationError.symlink(path)
        default: throw FileOperationError.notAFileOrFolder(path)
        }
    }

    /// removefileat with REMOVEFILE_RECURSIVE, relative to the opened parent folder. 0 on success, else an errno.
    fileprivate static func removeTree(_ parent: Int32, _ name: String) -> Int32 {
        guard let state = removefile_state_alloc() else { return ENOMEM }
        defer { removefile_state_free(state) }
        return removefileat(parent, name, state, removefile_flags_t(REMOVEFILE_RECURSIVE)) == 0 ? 0 : (errno == 0 ? EIO : errno)
    }
}

/// For tests and the fixture demo only: "Trash" is a folder inside the fixture, so the user's real Trash is never
/// touched. Deletes are real deletes (inside the fixture).
public struct FixtureTrash: FileOperations {
    public let trashFolder: String

    public init(trashFolder: String) {
        self.trashFolder = trashFolder
    }

    public func moveToTrash(_ path: String) throws -> String {
        try FileManager.default.createDirectory(atPath: trashFolder, withIntermediateDirectories: true)
        let name = (path as NSString).lastPathComponent
        var target = trashFolder + "/" + name
        if FileManager.default.fileExists(atPath: target) { target += " " + UUID().uuidString }
        guard rename(path, target) == 0 else {
            throw FileOperationError.trashFailed(path: path, message: String(cString: strerror(errno)))
        }
        return target
    }

    public func deleteRecursively(_ path: String) throws {
        try LiveFileOperations().deleteRecursively(path)
    }
}
