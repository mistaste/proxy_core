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
      url: "https://github.com/mistaste/proxy_core/releases/download/7.1.0/ProxyCoreKit.xcframework.zip",
      checksum: "1dd106f33701b041c229e577d8727c1ba76500963e1397310c1159ae707762f4"
    ),
  ]
)
