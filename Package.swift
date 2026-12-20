// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "InputGlide",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "InputGlide", targets: ["InputGlide"]),
    ],
    targets: [
        .executableTarget(
            name: "InputGlide",
            path: "Sources/InputGlide"
        ),
    ]
)
