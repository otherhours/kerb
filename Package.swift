// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "Kerb",
  platforms: [
    .macOS(.v26),
  ],
  products: [
    .executable(name: "Kerb", targets: ["Kerb"]),
    .library(name: "KerbCore", targets: ["KerbCore"]),
  ],
  targets: [
    .target(
      name: "KerbCore",
      path: "Sources/KerbCore",
      swiftSettings: [
        .swiftLanguageMode(.v5),
      ]
    ),
    .executableTarget(
      name: "Kerb",
      dependencies: ["KerbCore"],
      path: "Sources/Kerb",
      swiftSettings: [
        .swiftLanguageMode(.v5),
      ]
    ),
    .testTarget(
      name: "KerbCoreTests",
      dependencies: ["KerbCore"],
      path: "Tests/KerbCoreTests",
      swiftSettings: [
        .swiftLanguageMode(.v5),
      ]
    ),
  ]
)
