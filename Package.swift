// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "energiCAN",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        // xtool bundles this library product into the iOS app.
        .library(
            name: "energiCAN",
            targets: ["energiCAN"]
        ),
        // The Live Activity (Lock Screen / Dynamic Island) widget extension.
        .library(
            name: "energiCANWidget",
            targets: ["energiCANWidget"]
        ),
    ],
    targets: [
        .target(
            name: "energiCAN",
            resources: [
                .copy("Resources/energica-starter-signals.json"),
            ]
        ),
        // RideActivityAttributes.swift here is a symlink to the app's copy, so both agree.
        .target(name: "energiCANWidget"),
    ],
    swiftLanguageModes: [.v5]
)
