// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AITokenBar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "AITokenBar",
            path: "Sources/AITokenBar",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "AITokenBarTests",
            dependencies: ["AITokenBar"],
            path: "Tests/AITokenBarTests"
        ),
    ]
)
