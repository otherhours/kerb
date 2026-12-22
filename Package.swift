// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "Loupe",
  platforms: [
    .macOS(.v14),
  ],
  products: [
    .executable(name: "Loupe", targets: ["Loupe"]),
    .library(name: "LoupeCore", targets: ["LoupeCore"]),
  ],
  targets: [
    .target(
      name: "LoupeCore",
      path: "Sources/LoupeCore"
    ),
    .executableTarget(
      name: "Loupe",
      dependencies: ["LoupeCore"],
      path: "Sources/Loupe"
    ),
    .testTarget(
      name: "LoupeCoreTests",
      dependencies: ["LoupeCore"],
      path: "Tests/LoupeCoreTests"
    ),
  ]
)
