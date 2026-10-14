// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Magpie",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "Magpie", targets: ["Magpie"]),
    ],
    targets: [
        .executableTarget(
            name: "Magpie",
            path: "Magpie",
            exclude: [
                "Resources",
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        .testTarget(
            name: "MagpieTests",
            dependencies: ["Magpie"],
            path: "Tests/MagpieTests"
        ),
    ]
)
