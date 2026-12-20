// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PortConnect",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PortConnect", targets: ["PortConnect"]),
        .executable(name: "portconnect-cli", targets: ["portconnect-cli"]),
        .library(name: "PortConnectCore", targets: ["PortConnectCore"]),
    ],
    targets: [
        .target(name: "PortConnectCore", path: "Sources/PortConnectCore"),
        .executableTarget(name: "PortConnect", dependencies: ["PortConnectCore"], path: "Sources/PortConnect"),
        .executableTarget(name: "portconnect-cli", dependencies: ["PortConnectCore"], path: "Sources/portconnect-cli"),
        .testTarget(name: "PortConnectCoreTests", dependencies: ["PortConnectCore"], path: "Tests/PortConnectCoreTests"),
    ],
    swiftLanguageVersions: [.v5]
)
