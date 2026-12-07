// swift-tools-version:5.10
import Foundation
import PackageDescription

let infoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Info.plist").path

let package = Package(
    name: "AutoSheetApp",
    platforms: [.macOS(.v14)],
    targets: [
        // Modèle et logique d'édition du document de tablature, sans UI.
        .target(
            name: "TabEditing",
            path: "Sources/TabEditing"
        ),
        .executableTarget(
            name: "AutoSheetApp",
            dependencies: ["TabEditing"],
            path: "Sources/AutoSheetApp",
            linkerSettings: [
                // Inclut le motif d'accès au micro dans l'exécutable SwiftPM.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist", "-Xlinker", infoPlist,
                ], .when(platforms: [.macOS])),
            ]
        ),
        .testTarget(
            name: "TabEditingTests",
            dependencies: ["TabEditing"],
            path: "Tests/TabEditingTests"
        ),
    ]
)
