// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Darwin

/// One directory entry as returned by getattrlistbulk(2).
struct RawEntry {
    enum Kind { case file, directory, symlink, other }

    var name = ""
    var kind = Kind.other
    var deviceID: Int32 = 0
    var fileID: UInt64 = 0
    /// Modification time in seconds since 1970.
    var modified: Double = 0
    var ownerUID: UInt32 = 0
    /// Allocated bytes on disk, regular files only.
    var allocatedSize: Int64 = 0
    var linkCount: UInt32 = 0
    /// BSD flags (st_flags), when the reader asked for them.
    var flags: UInt32 = 0
    /// Non-zero when the attributes of this entry could not be read.
    var error: UInt32 = 0
}

/// Reads all entries of a directory with getattrlistbulk(2). One reader per walking task; not thread-safe.
final class BulkReader {
    private static let bufferSize = 256 * 1024
    private let buffer: UnsafeMutableRawPointer
    private var request: attrlist

    /// `flags`: also read each entry's BSD flags (to see dataless cloud placeholders).
    init(flags: Bool = false) {
        buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferSize, alignment: 16)
        request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
            | attrgroup_t(ATTR_CMN_ERROR) | attrgroup_t(ATTR_CMN_DEVID) | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_OWNERID) | attrgroup_t(ATTR_CMN_FILEID)
            | (flags ? attrgroup_t(ATTR_CMN_FLAGS) : 0)
        request.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
    }

    deinit { buffer.deallocate() }

    /// Appends every entry of the open directory `fd` to `entries`. Returns 0 or an errno value.
    /// Entries read before an error are kept.
    func readAll(fd: Int32, into entries: inout [RawEntry]) -> Int32 {
        while true {
            let count = getattrlistbulk(fd, &request, buffer, Self.bufferSize, 0)
            if count < 0 { return errno }
            if count == 0 { return 0 }
            var cursor = buffer
            for _ in 0..<count {
                let length = cursor.loadUnaligned(as: UInt32.self)
                entries.append(Self.parse(cursor))
                cursor += Int(length)
            }
        }
    }

    /// Parses one packed entry. Fields appear in attribute bit order, after the returned set and the error.
    private static func parse(_ start: UnsafeMutableRawPointer) -> RawEntry {
        var entry = RawEntry()
        var field = start + MemoryLayout<UInt32>.size
        let returned = field.loadUnaligned(as: attribute_set_t.self)
        field += MemoryLayout<attribute_set_t>.size
        let common = returned.commonattr, file = returned.fileattr

        if common & attrgroup_t(ATTR_CMN_ERROR) != 0 {
            entry.error = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        if common & attrgroup_t(ATTR_CMN_NAME) != 0 {
            let ref = field.loadUnaligned(as: attrreference_t.self)
            let namePointer = (field + Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
            entry.name = String(cString: namePointer)
            field += MemoryLayout<attrreference_t>.size
        }
        if common & attrgroup_t(ATTR_CMN_DEVID) != 0 {
            entry.deviceID = field.loadUnaligned(as: Int32.self)
            field += 4
        }
        if common & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            switch field.loadUnaligned(as: UInt32.self) {
            case VREG.rawValue: entry.kind = .file
            case VDIR.rawValue: entry.kind = .directory
            case VLNK.rawValue: entry.kind = .symlink
            default: entry.kind = .other
            }
            field += 4
        }
        if common & attrgroup_t(ATTR_CMN_MODTIME) != 0 {
            let ts = field.loadUnaligned(as: timespec.self)
            entry.modified = Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000
            field += MemoryLayout<timespec>.size
        }
        if common & attrgroup_t(ATTR_CMN_OWNERID) != 0 {
            entry.ownerUID = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        // ATTR_CMN_FLAGS (0x40000) comes after OWNERID (0x8000) and before FILEID (0x2000000).
        if common & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
            entry.flags = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        if common & attrgroup_t(ATTR_CMN_FILEID) != 0 {
            entry.fileID = field.loadUnaligned(as: UInt64.self)
            field += 8
        }
        if file & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 {
            entry.linkCount = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        if file & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 {
            entry.allocatedSize = field.loadUnaligned(as: Int64.self)
            field += 8
        }
        return entry
    }
}
