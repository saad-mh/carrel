// swift-tools-version:5.9
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "CarrelEngines",
    platforms: [.macOS(.v14)],
    products: [.library(name: "CarrelEngines", targets: ["CarrelEngines"])],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-markdown", from: "0.9.0")],
    targets: [
        .target(name: "CarrelEngines", dependencies: [.product(name: "Markdown", package: "swift-markdown")]),
        .testTarget(name: "CarrelEnginesTests", dependencies: ["CarrelEngines"]),
    ]
)
