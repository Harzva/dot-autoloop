// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "DotWorker",
  platforms: [
    .macOS(.v14)
  ],
  products: [
    .library(name: "DotWorkerCore", targets: ["DotWorkerCore"]),
    .executable(name: "DotWorker", targets: ["DotWorker"]),
  ],
  targets: [
    .target(
      name: "DotWorkerCore",
      path: "Sources/DotWorkerCore",
      linkerSettings: [
        .linkedLibrary("sqlite3"),
        .linkedFramework("AppKit"),
        .linkedFramework("ApplicationServices"),
      ]
    ),
    .executableTarget(
      name: "DotWorker",
      dependencies: ["DotWorkerCore"],
      path: "Sources/DotWorker"
    ),
    .testTarget(
      name: "DotWorkerTests",
      dependencies: ["DotWorkerCore"],
      path: "Tests/DotWorkerTests"
    ),
  ]
)
