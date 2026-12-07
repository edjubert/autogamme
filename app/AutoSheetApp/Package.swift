// swift-tools-version:5.10
import Foundation
import PackageDescription

let infoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Info.plist").path

let package = Package(
    name: "AutoSheetApp",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Modèles, document de tablature et géométrie partagés avec l'app iOS.
        .package(path: "../../packages/AutoSheetCore"),
    ],
    targets: [
        .executableTarget(
            name: "AutoSheetApp",
            dependencies: [.product(name: "AutoSheetCore", package: "AutoSheetCore")],
            path: ".",
            // Le dossier de ressources vit à côté du code (Resources/alphaTab),
            // d'où une racine de cible élargie au paquet.
            exclude: ["Info.plist", "AppIcon.icns", "Tests", "scripts"],
            sources: ["Sources/AutoSheetApp"],
            resources: [
                // Page alphaTab, moteur minifié, police de gravure et soundfont :
                // servis à la WKWebView par un WKURLSchemeHandler local.
                .copy("Resources/alphaTab"),
            ],
            linkerSettings: [
                // Inclut le motif d'accès au micro dans l'exécutable SwiftPM.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist", "-Xlinker", infoPlist,
                ], .when(platforms: [.macOS])),
            ]
        ),
        // Vérifie que les modèles partagés restent lisibles depuis l'app :
        // manifeste du CLI, historique encodé en dates ISO 8601.
        .testTarget(
            name: "AutoSheetAppTests",
            dependencies: [
                "AutoSheetApp",
                .product(name: "AutoSheetCore", package: "AutoSheetCore"),
            ],
            path: "Tests/AutoSheetAppTests"
        ),
    ]
)
