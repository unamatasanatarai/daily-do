// swift-tools-version: 5.7
import PackageDescription

let package = Package(
    name: "DayDo",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .executable(
            name: "DayDo",
            targets: ["DayDo"]
        )
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "DayDo",
            dependencies: [],
            path: "Sources/App"
        ),
        .testTarget(
            name: "AppTests",
            dependencies: ["DayDo"],
            path: "Tests/AppTests"
        )
    ]
)
