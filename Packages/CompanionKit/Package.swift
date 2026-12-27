// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "CompanionKit",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "CompanionKit", targets: ["CompanionKit"]),
  ],
  dependencies: [
    .package(path: "../SharedModels"),
  ],
  targets: [
    .target(
      name: "CompanionKit",
      dependencies: ["SharedModels"]
    ),
    .testTarget(
      name: "CompanionKitTests",
      dependencies: ["CompanionKit"]
    ),
  ]
)
