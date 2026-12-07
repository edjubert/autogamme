// swift-tools-version:5.10
import PackageDescription

/// Types et logique partagés entre l'app macOS et l'app iOS compagnon :
/// manifeste de génération, accordages, document de tablature et sa géométrie.
let package = Package(
    name: "AutoSheetCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "AutoSheetCore", targets: ["AutoSheetCore"]),
    ],
    targets: [
        .target(
            name: "AutoSheetCore",
            path: "Sources/AutoSheetCore"
        ),
        .testTarget(
            name: "AutoSheetCoreTests",
            dependencies: ["AutoSheetCore"],
            path: "Tests/AutoSheetCoreTests"
        ),
    ]
)
