// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import PackageDescription

let package = Package(
    name: "UnunuActions",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UnunuActions", targets: ["UnunuActions"]),
        .executable(name: "ununu-actions", targets: ["ununu-actions"]),
    ],
    dependencies: [
        // The final check and in-use decisions (and through it UnunuRules and UnunuScan).
        .package(path: "../UnunuSafety"),
        .package(path: "../UnunuRules"),
        // Volume capacity and local snapshots, for the measured gain.
        .package(path: "../UnunuScan"),
        // Test and fixture-demo helper only. Never add it to the library target.
        .package(path: "../UnunuFixtures"),
    ],
    targets: [
        .target(
            name: "UnunuActions",
            dependencies: [
                .product(name: "UnunuSafety", package: "UnunuSafety"),
                .product(name: "UnunuRules", package: "UnunuRules"),
                .product(name: "UnunuScan", package: "UnunuScan"),
            ]
        ),
        // plan: read-only. fixture-demo: cleans only a fixture it builds in a temporary folder.
        .executableTarget(
            name: "ununu-actions",
            dependencies: [
                "UnunuActions",
                .product(name: "UnunuSafety", package: "UnunuSafety"),
                .product(name: "UnunuRules", package: "UnunuRules"),
                .product(name: "UnunuScan", package: "UnunuScan"),
                // Only for fixture-demo, which cleans a fixture in a temporary folder.
                .product(name: "UnunuFixtures", package: "UnunuFixtures"),
            ]
        ),
        .testTarget(
            name: "UnunuActionsTests",
            dependencies: [
                "UnunuActions",
                .product(name: "UnunuSafety", package: "UnunuSafety"),
                .product(name: "UnunuRules", package: "UnunuRules"),
                .product(name: "UnunuScan", package: "UnunuScan"),
                .product(name: "UnunuFixtures", package: "UnunuFixtures"),
            ]
        ),
    ]
)
