// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AutoSheetApp",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "AutoSheetApp",
            path: "Sources/AutoSheetApp"
        )
    ]
)
