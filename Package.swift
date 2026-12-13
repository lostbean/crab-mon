// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "CrabMon",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "CrabMonCore", targets: ["CrabMonCore"]),
    .library(name: "CrabMonSystem", targets: ["CrabMonSystem"]),
    .executable(name: "crab-probe", targets: ["crab-probe"]),
  ],
  targets: [
    .target(name: "CrabMonCore"),
    .target(name: "CrabMonSystem", dependencies: ["CrabMonCore"]),
    .executableTarget(name: "crab-probe", dependencies: ["CrabMonCore", "CrabMonSystem"]),
    .testTarget(name: "CrabMonCoreTests", dependencies: ["CrabMonCore"]),
    .testTarget(name: "CrabMonSystemTests", dependencies: ["CrabMonSystem"]),
  ]
)
