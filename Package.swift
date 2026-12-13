// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "tinyTV-Kids",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "TinyTVKidsCore", targets: ["TinyTVKidsCore"]),
        .executable(name: "tinyTVKidsApp", targets: ["tinyTVKidsApp"])
    ],
    targets: [
        .target(name: "TinyTVKidsCore"),
        .executableTarget(name: "tinyTVKidsApp", dependencies: ["TinyTVKidsCore"], resources: [.process("Resources")]),
        .testTarget(name: "TinyTVKidsCoreTests", dependencies: ["TinyTVKidsCore"], resources: [.process("Fixtures")])
    ]
)
