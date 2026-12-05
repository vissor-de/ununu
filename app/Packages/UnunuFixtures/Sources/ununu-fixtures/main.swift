// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import Foundation
import UnunuFixtures

// Usage:
//   swift run ununu-fixtures <path>
//   swift run ununu-fixtures --remove <path>

let args = Array(CommandLine.arguments.dropFirst())

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let usage = "usage: ununu-fixtures <path>\n       ununu-fixtures --remove <path>"

do {
    switch args.count {
    case 1 where !args[0].hasPrefix("-"):
        let manifest = try FixtureHome.build(at: URL(fileURLWithPath: args[0]))
        let t = manifest.totals
        print(manifest.root)
        print("items:          \(manifest.items.count)")
        print("logicalBytes:   \(t.logicalBytes)")
        print("uniqueBytes:    \(t.uniqueBytes)")
        print("hardLinkGroups: \(t.hardLinkGroups)")
    case 2 where args[0] == "--remove":
        let root = URL(fileURLWithPath: args[1])
        try FixtureHome.remove(at: root)
        print("removed \(root.standardizedFileURL.path)")
    default:
        fail(usage, code: 2)
    }
} catch {
    fail("error: \(error)", code: 1)
}
