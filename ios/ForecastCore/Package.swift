// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ForecastCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "ForecastCore", targets: ["ForecastCore"])],
    targets: [
        .target(name: "ForecastCore"),
        .testTarget(name: "ForecastCoreTests", dependencies: ["ForecastCore"]),
    ]
)
