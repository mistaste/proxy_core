// swift-tools-version: 5.9

import PackageDescription

let package = Package(
  name: "ProxyCoreKit",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(name: "ProxyCoreKit", targets: ["ProxyCoreKit"]),
  ],
  targets: [
    .binaryTarget(
      name: "ProxyCoreKit",
      url: "https://github.com/mistaste/proxy_core/releases/download/7.2.0/ProxyCoreKit.xcframework.zip",
      checksum: "71db78b91127bbdef448045f126bfa56b82de30cfa87434c8adee98b1ab1d0ae"
    ),
  ]
)
