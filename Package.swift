// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClaudeSwitcher",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "ClaudeSwitcher", targets: ["ClaudeSwitcher"])
    ],
    targets: [
        .executableTarget(
            name: "ClaudeSwitcher",
            path: "Sources/ClaudeSwitcher"
        )
    ]
)
