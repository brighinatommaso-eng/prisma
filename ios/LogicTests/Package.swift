// swift-tools-version: 6.0
// Unit tests for the app's pure logic (spec §8), run with `swift test` on the macOS
// runner. Each source under Sources/PrismaLogic is a symlink to the app's own file,
// so the test compiles exactly what ships, and the Xcode project knows nothing of it.
import PackageDescription

let package = Package(
    name: "LogicTests",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PrismaLogic", path: "Sources/PrismaLogic"),
        .testTarget(name: "PrismaLogicTests", dependencies: ["PrismaLogic"], path: "Tests/PrismaLogicTests"),
    ]
)
