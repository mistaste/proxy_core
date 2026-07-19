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
      url: "https://github.com/mistaste/proxy_core/releases/download/7.2.2/ProxyCoreKit.xcframework.zip",
      checksum: "bbac733a549e67f6ba2084b5eea800724019dd612cd4ee43e702061a329ffe9e"
    ),
  ]
)
