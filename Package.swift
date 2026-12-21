// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DeployBar",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "DeployBar")]
)
