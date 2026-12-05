// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import PackageDescription

let package = Package(
    name: "UnunuScan",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UnunuScan", targets: ["UnunuScan"]),
        .executable(name: "ununu-scan", targets: ["ununu-scan"]),
    ],
    dependencies: [
        // Test helper only. Never add it to the library target.
        .package(path: "../UnunuFixtures"),
    ],
    targets: [
        .target(name: "UnunuScan"),
        // Read-only command-line tool: measures a folder and prints the result.
        .executableTarget(name: "ununu-scan", dependencies: ["UnunuScan"]),
        .testTarget(
            name: "UnunuScanTests",
            dependencies: [
                "UnunuScan",
                .product(name: "UnunuFixtures", package: "UnunuFixtures"),
            ]
        ),
    ]
)
