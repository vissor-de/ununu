// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

import PackageDescription

let package = Package(
    name: "UnunuFixtures",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "UnunuFixtures", targets: ["UnunuFixtures"]),
        .executable(name: "ununu-fixtures", targets: ["ununu-fixtures"]),
    ],
    targets: [
        .target(name: "UnunuFixtures"),
        .executableTarget(name: "ununu-fixtures", dependencies: ["UnunuFixtures"]),
        .testTarget(name: "UnunuFixturesTests", dependencies: ["UnunuFixtures"]),
    ]
)
