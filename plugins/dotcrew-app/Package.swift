// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "DotCrew",
  platforms: [
    .macOS(.v14)
  ],
  products: [
    .library(name: "DotCrewCore", targets: ["DotCrewCore"]),
    .executable(name: "DotCrew", targets: ["DotCrew"]),
  ],
  targets: [
    .target(
      name: "DotCrewCore",
      path: "Sources/DotCrewCore",
      linkerSettings: [
        .linkedLibrary("sqlite3"),
        .linkedFramework("AppKit"),
        .linkedFramework("ApplicationServices"),
        .linkedFramework("WebKit"),
      ]
    ),
    .executableTarget(
      name: "DotCrew",
      dependencies: ["DotCrewCore"],
      path: "Sources/DotCrew",
      linkerSettings: [
        .linkedFramework("AppKit"),
        .linkedFramework("WebKit"),
        .linkedFramework("SwiftUI"),
      ]
    ),
    .testTarget(
      name: "DotCrewTests",
      dependencies: ["DotCrewCore"],
      path: "Tests/DotCrewTests"
    ),
  ]
)
