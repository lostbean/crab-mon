// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "CrabMon",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "CrabMonCore", targets: ["CrabMonCore"]),
    .executable(name: "crab-probe", targets: ["crab-probe"]),
  ],
  targets: [
    .target(name: "CrabMonCore"),
    .executableTarget(name: "crab-probe", dependencies: ["CrabMonCore"]),
    .testTarget(name: "CrabMonCoreTests", dependencies: ["CrabMonCore"]),
  ]
)
