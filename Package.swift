// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WorkoutMergeCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "WorkoutMergeCore", targets: ["WorkoutMergeCore"])],
    targets: [
        .target(name: "WorkoutMergeCore", path: "Core"),
        .testTarget(name: "WorkoutMergeCoreTests", dependencies: ["WorkoutMergeCore"], path: "Tests")
    ]
)
