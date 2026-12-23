// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AuroraOTA",
    platforms: [
        .iOS(.v16),
    ],
    products: [
        // xtool 要求主 App 是唯一的 library 产物，@main 写在 AuroraOTAApp.swift 中
        .library(
            name: "AuroraOTA",
            targets: ["AuroraOTA"]
        ),
    ],
    targets: [
        .target(
            name: "AuroraOTA",
            path: "Sources/AuroraOTA"
        ),
    ],
    swiftLanguageModes: [.v5]
)
