// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClaudeBro",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ClaudeBro",
            path: "Sources/ClaudeBro"
        )
    ]
)
