// swift-tools-version: 6.2

// The benchmark library as a Rex module with the Node half (RexNodeAPI). The same dylib also loads through
// rex-node's table host. Same Swift bodies as ../nodeswift.
import PackageDescription

let package = Package(
  name: "BenchRex",
  platforms: [.macOS(.v15)],
  products: [.library(name: "BenchRex", type: .dynamic, targets: ["BenchRex"])],
  dependencies: [.package(path: "../../../../rex-apple")],
  targets: [
    .target(name: "BenchRex", dependencies: [
      .product(name: "RexCore", package: "rex-apple"),
      .product(name: "RexNodeAPI", package: "rex-apple"),
    ], swiftSettings: [.define("REX_NODE")]),
  ],
  swiftLanguageModes: [.v6]
)
