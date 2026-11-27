// swift-tools-version:5.9
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "CarrelServices",
    platforms: [.macOS(.v14)],
    products: [.library(name: "CarrelServices", targets: ["CarrelServices"])],
    targets: [
        .target(name: "CarrelServices"),
        .testTarget(name: "CarrelServicesTests", dependencies: ["CarrelServices"]),
    ]
)
