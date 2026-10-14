// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Mag",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "Mag", targets: ["Mag"]),
    ],
    targets: [
        .executableTarget(
            name: "Mag",
            path: "Mag",
            exclude: [
                "Resources",
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        .testTarget(
            name: "MagTests",
            dependencies: ["Mag"],
            path: "Tests/MagTests"
        ),
    ]
)
