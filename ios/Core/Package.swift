// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "AspiCore", products: [.library(name: "AspiCore", targets: ["AspiCore"])],
    targets: [.target(name: "AspiCore"), .testTarget(name: "AspiCoreTests", dependencies: ["AspiCore"])])
