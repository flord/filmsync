// swift-tools-version: 5.10
import PackageDescription

let package = Package(
  name: "FilmSync",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "SyncCore"),
    .executableTarget(name: "FilmSync", dependencies: ["SyncCore"]),
    .testTarget(name: "SyncCoreTests", dependencies: ["SyncCore"]),
    .testTarget(name: "FilmSyncTests", dependencies: ["FilmSync", "SyncCore"]),
  ]
)
