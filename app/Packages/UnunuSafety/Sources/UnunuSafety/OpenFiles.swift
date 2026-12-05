// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

/// Which processes have a file open right now, from proc_listpidspath(3). Read-only; it never signals a process.
///
/// Large files uses it so a file an app has open (a running virtual machine's disk, a video in an editor) is never
/// moved to the Trash under it.
public enum OpenFiles {
    /// Most files inside a folder item (a virtual machine bundle) that are checked; a bundle has a handful.
    fileprivate static let folderFileLimit = 2_000

    /// The reasons a file, or any file inside a folder item, is open: "<App> is open" for a process inside an app
    /// bundle, "<name> is running" for any other. Empty when nothing has it open, or when it cannot be told.
    public static func users(of path: String, isFolder: Bool) -> [InUseReason] {
        var pids = Set<Int32>()
        for file in files(path, isFolder: isFolder) { pids.formUnion(openingPids(file)) }
        pids.remove(getpid())
        var reasons: [InUseReason] = []
        for pid in pids.sorted() {
            let reason: InUseReason
            if let executable = SystemSnapshotter.executablePath(pid), let app = SystemSnapshotter.appInfo(executable) {
                reason = .appRunning(name: app.name ?? app.bundleId ?? (executable as NSString).lastPathComponent)
            } else {
                reason = .processRunning(name: processName(pid))
            }
            if !reasons.contains(reason) { reasons.append(reason) }
        }
        return reasons
    }

    static func files(_ path: String, isFolder: Bool) -> [String] {
        guard isFolder else { return [path] }
        var result = [path]
        let enumerator = FileManager.default.enumerator(atPath: path)
        while let relative = enumerator?.nextObject() as? String, result.count < folderFileLimit {
            result.append(path + "/" + relative)
        }
        return result
    }

    fileprivate static func openingPids(_ path: String) -> [Int32] {
        let needed = proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, path, 0, nil, 0)
        guard needed > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(needed) / MemoryLayout<Int32>.size + 16)
        let bytes = proc_listpidspath(UInt32(PROC_ALL_PIDS), 0, path, 0, &pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard bytes > 0 else { return [] }
        return pids.prefix(Int(bytes) / MemoryLayout<Int32>.size).filter { $0 > 0 }
    }

    static func processName(_ pid: Int32) -> String {
        var buffer = [UInt8](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : "Process \(pid)"
    }
}
