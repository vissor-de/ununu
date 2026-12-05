// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuScan

/// A matched item that counts towards cleanable bytes (not in use, not a never rule).
struct MapMatch: Equatable, Sendable {
    var path: String
    var bytes: Int64
    var ruleId: String
}

/// One tile of the Space map: an area, a folder, free space or "Other".
struct MapTile: Identifiable, Equatable, Sendable {
    /// `managed`: used space on macOS's own volumes, which the scan cannot see into.
    enum Kind: Equatable, Sendable { case area(Area), folder, free, other, managed }

    var id: String
    var kind: Kind
    var name: String
    var bytes: Int64
    var cleanableBytes: Int64
    /// Paths as the user knows them (without /System/Volumes/Data). An area has one per root.
    var paths: [String]
    /// The area whose bytes this tile shows (nil for Free).
    var area: Area?
    var canDrill: Bool
    /// What an Other tile gathers.
    var members: [MapTile] = []

    /// The path Show in Finder reveals; nil for Free, Other and System and macOS managed.
    var revealPath: String? {
        switch kind {
        case .free, .other, .managed: return nil
        case .area(let area): return area == .systemAndMacOS ? nil : paths.first
        case .folder: return paths.first
        }
    }

    /// The hover text: the path or paths (an area or Other named first, since short tiles drop the name), then the
    /// size and the cleanable part.
    var tooltip: String {
        let named: Bool
        switch kind {
        case .area, .other: named = !paths.isEmpty
        case .folder, .free, .managed: named = false
        }
        let where_ = kind == .free ? name : (paths.isEmpty ? name : (named ? name + "\n" : "")
            + paths.prefix(8).joined(separator: "\n") + (paths.count > 8 ? "\n\(paths.count - 8) more" : ""))
        let cleanable = cleanableBytes > 0 ? "\n\(ByteSize(cleanableBytes).text) cleanable" : ""
        return "\(where_)\n\(ByteSize(bytes).text)\(cleanable)"
    }
}

/// A row of the detail panel's child bars.
struct MapBar: Equatable, Sendable {
    var name: String
    var bytes: Int64
    var hasCleanable: Bool
    /// The fill when the child has nothing cleanable: the colour of the area it belongs to.
    var colour: MapColour = .neutral
}

/// The fill of a Space map tile (design/README.md "Space map colours", Map.html variant "bold"): one colour per area,
/// never purple or indigo, since lavender means cleanable. Each maps to a palette token in SpaceMapScreen.
enum MapColour: Equatable, Sendable, CaseIterable {
    case neutral, developer, projects, apps, library, downloads, files, creative
    /// Free: transparent with a dashed line.
    case free

    /// Ink text on every colour fill, white only on mapNeutral: white is under 4.5:1 on mapDeveloper and mapCreative
    /// in both modes, ink reaches it on every colour fill (mapDeveloper light is #1485FF for this, 4.57:1;
    /// ContrastPairs).
    var inkText: Bool {
        switch self {
        case .projects, .apps, .library, .downloads, .files, .developer, .creative: true
        case .neutral, .free: false
        }
    }

    static func of(_ area: Area) -> MapColour {
        switch area {
        case .developerTools: .developer
        case .projects: .projects
        case .apps: .apps
        case .libraryAndAppData: .library
        case .downloads: .downloads
        case .userFiles: .files
        case .creativeTools: .creative
        case .free: .free
        case .systemAndMacOS, .otherUsers, .trash, .snapshots: .neutral
        }
    }
}

extension MapTile {
    /// Below the top level every tile takes the colour of its area. Other and macOS managed are neutral.
    var colour: MapColour {
        switch kind {
        case .free: .free
        case .other, .managed: .neutral
        case .area, .folder: area.map(MapColour.of) ?? .neutral
        }
    }
}
