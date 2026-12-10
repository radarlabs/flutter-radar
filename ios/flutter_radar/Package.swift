// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "flutter_radar",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "flutter-radar", targets: ["flutter_radar"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        // scripts/native-sdk-sync.mjs updates these pins.
        .package(url: "https://github.com/radarlabs/radar-sdk-ios-spm.git", exact: "4.1.0"),
        .package(url: "https://github.com/radarlabs/radar-sdk-ios-fraud-spm.git", exact: "1.6.0")
    ],
    targets: [
        .target(
            name: "flutter_radar",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                .product(name: "RadarSDK", package: "radar-sdk-ios-spm"),
                .product(name: "RadarSDKMotion", package: "radar-sdk-ios-spm"),
                .product(name: "RadarSDKFraud", package: "radar-sdk-ios-fraud-spm")
            ]
        )
    ]
)
