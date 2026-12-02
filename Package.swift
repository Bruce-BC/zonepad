// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "zonepad",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "zonepad", targets: ["zonepad"]),
        .library(name: "ZonepadCore", targets: ["ZonepadCore"]),
        .library(name: "ZonepadKit", targets: ["ZonepadKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/dduan/TOMLDecoder.git", exact: "0.4.5"),
    ],
    targets: [
        .target(name: "ZonepadCore", dependencies: [.product(name: "TOMLDecoder", package: "TOMLDecoder")]),
        .target(name: "ZonepadKit", dependencies: ["ZonepadCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "zonepad", dependencies: ["ZonepadCore", "ZonepadKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ZonepadCoreTests", dependencies: ["ZonepadCore"]),
        .testTarget(name: "ZonepadKitTests", dependencies: ["ZonepadKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
