// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "Dito",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "Dito", path: "Sources/Dito")]
)
