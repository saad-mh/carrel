// swift-tools-version:5.9
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "CarrelEngines",
    platforms: [.macOS(.v14)],
    products: [.library(name: "CarrelEngines", targets: ["CarrelEngines"])],
    targets: [
        .target(name: "CarrelEngines"),
        .testTarget(name: "CarrelEnginesTests", dependencies: ["CarrelEngines"]),
    ]
)
