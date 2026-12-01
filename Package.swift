// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MoleDesk",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MoleDesk", targets: ["MoleDesk"])
    ],
    targets: [
        .target(
            name: "MoleCore",
            path: "Sources/MoleCore"
        ),
        .executableTarget(
            name: "MoleDesk",
            dependencies: ["MoleCore"],
            path: "Sources/MoleDesk"
        ),
        .testTarget(
            name: "MoleCoreTests",
            dependencies: ["MoleCore"],
            path: "Tests/MoleCoreTests"
        ),
    ]
)
