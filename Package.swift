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
    ],
    targets: [
        .target(
            name: "energiCAN",
            resources: [
                .copy("Resources/energica-starter-signals.json"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
