// swift-tools-version: 6.0

import PackageDescription

let package = Package(
  name: "HerdrStudio",
  platforms: [
    .macOS(.v14)
  ],
  products: [
    .executable(name: "HerdrStudio", targets: ["HerdrStudio"])
  ],
  dependencies: [
    .package(
      url: "https://github.com/migueldeicaza/SwiftTerm.git",
      .upToNextMinor(from: "1.13.0")
    )
  ],
  targets: [
    .executableTarget(
      name: "HerdrStudio",
      dependencies: [
        .product(name: "SwiftTerm", package: "SwiftTerm")
      ]
    ),
    .testTarget(
      name: "HerdrStudioTests",
      dependencies: ["HerdrStudio"]
    ),
  ]
)
