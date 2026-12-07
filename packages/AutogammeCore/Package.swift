// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AutogammeCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "AutogammeCore", targets: ["AutogammeCore"]),
    ],
    targets: [
        .target(
            name: "AutogammeCore",
            path: "Sources/AutogammeCore"
        ),
        .testTarget(
            name: "AutogammeCoreTests",
            dependencies: ["AutogammeCore"],
            path: "Tests/AutogammeCoreTests"
        ),
    ]
)
