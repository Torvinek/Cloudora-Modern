// swift-tools-version: 5.9
import PackageDescription

let package = Package(name: "Cloudora", platforms: [.macOS(.v12), .iOS(.v15)],
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21")],
    targets: [.target(name: "Cloudora", dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")], path: "Cloudora/Core"),
              .testTarget(name: "CloudoraTests", dependencies: ["Cloudora", .product(name: "ZIPFoundation", package: "ZIPFoundation")], path: "Tests")])
