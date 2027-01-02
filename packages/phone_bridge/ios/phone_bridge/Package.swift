// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "phone_bridge",
    platforms: [
        .iOS("13.0")
    ],
    products: [
        .library(name: "phone-bridge", targets: ["phone_bridge"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "phone_bridge",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ]
        )
    ]
)
