// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation

public struct ScanOptions: Sendable, Equatable {
    /// Directory nodes deeper than this below the root are measured and added to their ancestors,
    /// but not kept in the tree. The root is depth 0.
    public var retainDepth: Int
    /// Absolute paths that are walked for size, but whose children are not kept.
    public var collapsedPaths: Set<String>
    /// Do not enter directories on a different device than the scan root.
    public var stayOnVolume: Bool
    /// Number of worker threads reading directories. `nil` means the performance core count.
    public var maxConcurrency: Int?
    /// Entry names recorded in `ScanNode.markers` when they appear directly inside a directory.
    public var markerFileNames: Set<String>
    /// Name suffixes (such as ".xcodeproj") recorded in `ScanNode.markers` as the suffix itself.
    public var markerSuffixes: Set<String>
    /// Directories with one of these exact names are walked for size, but their children are not kept.
    public var collapsedNames: Set<String>
    /// When true, a hard-linked file that also has links outside this scan (fewer occurrences seen than its link
    /// count) adds no bytes to `allocatedSize`: every occurrence adds to `sharedElsewhereBytes` instead, because
    /// removing what was scanned would not free it. Files whose links are all inside the scan are still counted once.
    public var countExternalLinksAsShared: Bool

    public init(retainDepth: Int = 6, collapsedPaths: Set<String> = [], stayOnVolume: Bool = true, maxConcurrency: Int? = nil,
                markerFileNames: Set<String> = [], markerSuffixes: Set<String> = [], collapsedNames: Set<String> = [],
                countExternalLinksAsShared: Bool = false) {
        self.retainDepth = retainDepth
        self.collapsedPaths = collapsedPaths
        self.stayOnVolume = stayOnVolume
        self.maxConcurrency = maxConcurrency
        self.markerFileNames = markerFileNames
        self.markerSuffixes = markerSuffixes
        self.collapsedNames = collapsedNames
        self.countExternalLinksAsShared = countExternalLinksAsShared
    }
}

public struct ScanNode: Sendable, Equatable, Codable {
    public var path: String
    public var name: String
    /// Sum of the allocated size of all regular files inside, at any depth. Each inode is counted once in the whole scan.
    public var allocatedSize: Int64
    /// Bytes inside this subtree that are hard links counted at another location.
    /// Deleting this folder alone would not free them.
    public var sharedElsewhereBytes: Int64
    /// Non-directory entries inside, at any depth (regular files, symlinks and other special files).
    public var fileCount: Int
    /// Directories inside, at any depth.
    public var directoryCount: Int
    /// Newest modification date of anything inside, including the directory itself.
    public var newestModification: Date?
    public var ownerUID: UInt32
    /// False when this directory or anything below it could not be read.
    public var fullyReadable: Bool
    /// Directory children, largest first. Empty past `retainDepth` and for collapsed paths.
    public var children: [ScanNode]
    /// Names from `markerFileNames` (and suffixes from `markerSuffixes`) found directly inside this directory.
    public var markers: Set<String>

    public init(path: String, name: String, allocatedSize: Int64, sharedElsewhereBytes: Int64 = 0,
                fileCount: Int, directoryCount: Int,
                newestModification: Date?, ownerUID: UInt32, fullyReadable: Bool, children: [ScanNode],
                markers: Set<String> = []) {
        self.path = path
        self.name = name
        self.allocatedSize = allocatedSize
        self.sharedElsewhereBytes = sharedElsewhereBytes
        self.fileCount = fileCount
        self.directoryCount = directoryCount
        self.newestModification = newestModification
        self.ownerUID = ownerUID
        self.fullyReadable = fullyReadable
        self.children = children
        self.markers = markers
    }

    /// A copy that keeps nodes up to `maxDepth` levels below this one, and only children of at least `minBytes`.
    /// Every kept node keeps its own values unchanged, so parents still include dropped children's bytes.
    public func pruned(maxDepth: Int, minBytes: Int64) -> ScanNode {
        var copy = self
        copy.children = maxDepth > 0
            ? children.filter { $0.allocatedSize >= minBytes }.map { $0.pruned(maxDepth: maxDepth - 1, minBytes: minBytes) }
            : []
        return copy
    }

    /// The retained node at `path`, searching this node and its descendants.
    public func node(at path: String) -> ScanNode? {
        if self.path == path { return self }
        guard path.hasPrefix(self.path.hasSuffix("/") ? self.path : self.path + "/") else { return nil }
        for child in children {
            if let found = child.node(at: path) { return found }
        }
        return nil
    }
}

public struct ScanProgress: Sendable, Equatable {
    public var filesScanned: Int
    public var bytesScanned: Int64
    public var currentPath: String

    public init(filesScanned: Int, bytesScanned: Int64, currentPath: String) {
        self.filesScanned = filesScanned
        self.bytesScanned = bytesScanned
        self.currentPath = currentPath
    }
}

public struct ScanResult: Sendable {
    public var root: ScanNode
    /// Sorted.
    public var unreadablePaths: [String]
    /// Directories on another volume that were not entered. Sorted.
    public var skippedMountPoints: [String]
    public var duration: TimeInterval
    /// Total bytes not counted again because of hard-link dedupe.
    public var hardLinkSavings: Int64

    public init(root: ScanNode, unreadablePaths: [String], skippedMountPoints: [String], duration: TimeInterval,
                hardLinkSavings: Int64 = 0) {
        self.root = root
        self.unreadablePaths = unreadablePaths
        self.skippedMountPoints = skippedMountPoints
        self.duration = duration
        self.hardLinkSavings = hardLinkSavings
    }
}

public enum ScanError: Error, Equatable, CustomStringConvertible {
    case rootNotFound(String)
    case rootNotADirectory(String)

    public var description: String {
        switch self {
        case .rootNotFound(let p): "\(p) does not exist."
        case .rootNotADirectory(let p): "\(p) is not a directory."
        }
    }
}
