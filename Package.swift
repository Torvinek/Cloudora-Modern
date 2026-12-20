// swift-tools-version: 5.9
import PackageDescription

let package = Package(name: "Cloudora", platforms: [.macOS(.v12), .iOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.21"),
        .package(url: "https://github.com/amosavian/AMSMB2.git", exact: "4.0.3"),
        .package(url: "https://github.com/RuiNelson/SwiftSFTP.git", exact: "3.1.0")
    ],
    targets: [.target(name: "Cloudora", dependencies: [
                  .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                  .product(name: "AMSMB2", package: "AMSMB2"),
                  .product(name: "SwiftSFTP", package: "SwiftSFTP")
              ], path: "Cloudora/Core"),
              .testTarget(name: "CloudoraTests", dependencies: ["Cloudora", .product(name: "ZIPFoundation", package: "ZIPFoundation")], path: "Tests")])
