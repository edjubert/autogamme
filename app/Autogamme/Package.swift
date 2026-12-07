// swift-tools-version:5.10
import Foundation
import PackageDescription

let infoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Info.plist").path

let package = Package(
    name: "Autogamme",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../packages/AutogammeCore"),
    ],
    targets: [
        .executableTarget(
            name: "Autogamme",
            dependencies: [.product(name: "AutogammeCore", package: "AutogammeCore")],
            path: ".",
            exclude: ["Info.plist", "AppIcon.icns", "Tests", "scripts"],
            sources: ["Sources/Autogamme"],
            resources: [
                .copy("Resources/alphaTab"),
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist", "-Xlinker", infoPlist,
                ], .when(platforms: [.macOS])),
            ]
        ),
        .testTarget(
            name: "AutogammeTests",
            dependencies: [
                "Autogamme",
                .product(name: "AutogammeCore", package: "AutogammeCore"),
            ],
            path: "Tests/AutogammeTests"
        ),
    ]
)
