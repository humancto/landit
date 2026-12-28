// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Landit",
    platforms: [
        .macOS(.v14),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        .package(url: "https://github.com/scinfu/SwiftSoup", from: "2.7.0"),
        .package(url: "https://github.com/kishikawakatsumi/KeychainAccess", from: "4.2.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "Landit",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                "SwiftSoup",
                "KeychainAccess",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Landit",
            resources: [
                .copy("Resources/Landit.entitlements"),
                .copy("Resources/AppIcon.icns"),
                .copy("Resources/auto_apply.py"),
                .copy("Resources/jobspy_search.py"),
                .copy("Resources/greenhouse_slugs.json"),
                .copy("Resources/lever_slugs.json"),
                .copy("Resources/ashby_slugs.json"),
            ],
            swiftSettings: [
                // Already implied by Swift 6 language mode (tools-version 6.0);
                // stated explicitly so the strict-concurrency intent survives a
                // future language-mode change.
                .enableUpcomingFeature("StrictConcurrency"),
            ]
        ),
        .testTarget(
            name: "LanditTests",
            dependencies: ["Landit"],
            path: "LanditTests",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
            ]
        ),
    ]
)
