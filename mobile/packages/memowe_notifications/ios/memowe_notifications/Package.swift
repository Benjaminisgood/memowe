// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "memowe_notifications",
    platforms: [.iOS(.v13)],
    products: [.library(name: "memowe-notifications", targets: ["memowe_notifications"])],
    dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
    targets: [.target(name: "memowe_notifications", dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework")
    ])]
)
