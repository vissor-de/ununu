// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import PackageDescription

let package = Package(
    name: "UnunuSafety",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UnunuSafety", targets: ["UnunuSafety"]),
        .executable(name: "ununu-safety", targets: ["ununu-safety"]),
    ],
    dependencies: [
        // The guard checks matches of rules (and through UnunuRules, scan results).
        .package(path: "../UnunuRules"),
        // Test helper only. Never add it to the library target.
        .package(path: "../UnunuFixtures"),
    ],
    targets: [
        .target(name: "UnunuSafety", dependencies: [.product(name: "UnunuRules", package: "UnunuRules")]),
        // Read-only: swift run ununu-safety audit <rules.json> [--home <path>]
        .executableTarget(name: "ununu-safety", dependencies: ["UnunuSafety", .product(name: "UnunuRules", package: "UnunuRules")]),
        .testTarget(
            name: "UnunuSafetyTests",
            dependencies: [
                "UnunuSafety",
                .product(name: "UnunuRules", package: "UnunuRules"),
                .product(name: "UnunuFixtures", package: "UnunuFixtures"),
            ],
            // Anonymised copies of real `xcrun simctl` output, for the parser.
            resources: [.copy("Resources")]
        ),
    ]
)
