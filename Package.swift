// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MotoCAN",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        // xtool bundles this library product into the iOS app.
        .library(
            name: "MotoCAN",
            targets: ["MotoCAN"]
        ),
    ],
    targets: [
        .target(
            name: "MotoCAN",
            resources: [
                .copy("Resources/energica-starter-signals.json"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
