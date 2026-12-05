// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import PackageDescription

let package = Package(
    name: "UnunuRules",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UnunuRules", targets: ["UnunuRules"]),
        .executable(name: "ununu-rules", targets: ["ununu-rules"]),
    ],
    dependencies: [
        // Matched folders are measured with DirectoryWalker.
        .package(path: "../UnunuScan"),
        // Test helper only. Never add it to the library target.
        .package(path: "../UnunuFixtures"),
    ],
    targets: [
        .target(name: "UnunuRules", dependencies: [.product(name: "UnunuScan", package: "UnunuScan")]),
        // swift run ununu-rules validate <file> | match <file>
        .executableTarget(name: "ununu-rules", dependencies: ["UnunuRules"]),
        .testTarget(
            name: "UnunuRulesTests",
            dependencies: [
                "UnunuRules",
                .product(name: "UnunuFixtures", package: "UnunuFixtures"),
            ],
            resources: [.copy("Resources")]
        ),
    ]
)
