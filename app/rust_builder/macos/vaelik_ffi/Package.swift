// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "vaelik_ffi",
    platforms: [
        .macOS("13.0")
    ],
    products: [
        .library(name: "vaelik-ffi", targets: ["vaelik_ffi"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "vaelik_ffi",
            dependencies: [],
            cSettings: [
                .headerSearchPath("include")
            ]
        )
    ]
)
