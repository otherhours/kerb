// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "Kerb",
  platforms: [
    .macOS(.v14),
  ],
  products: [
    .executable(name: "Kerb", targets: ["Kerb"]),
    .library(name: "KerbCore", targets: ["KerbCore"]),
  ],
  targets: [
    .target(
      name: "KerbCore",
      path: "Sources/KerbCore"
    ),
    .executableTarget(
      name: "Kerb",
      dependencies: ["KerbCore"],
      path: "Sources/Kerb"
    ),
    .testTarget(
      name: "KerbCoreTests",
      dependencies: ["KerbCore"],
      path: "Tests/KerbCoreTests"
    ),
  ]
)
