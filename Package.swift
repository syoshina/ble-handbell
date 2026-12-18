// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WirelessOrchestra",
    platforms: [.iOS(.v16)],
    products: [.library(name: "SignalCore", targets: ["SignalCore"])],
    targets: [
        .target(name: "SignalCore"),
        .testTarget(name: "SignalCoreTests", dependencies: ["SignalCore"])
    ]
)
