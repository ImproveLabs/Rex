// swift-tools-version: 6.3

// The benchmark library as a Rexc module with the Node half (RexcNodeAPI). The same dylib also loads through
// rexc-node's table host. Same Swift bodies as ../nodeswift.
import PackageDescription

let package = Package(
  name: "BenchRexc",
  platforms: [.macOS(.v15)],
  products: [.library(name: "BenchRexc", type: .dynamic, targets: ["BenchRexc"])],
  dependencies: [.package(path: "../../../../rexc-apple")],
  targets: [
    .target(name: "BenchRexc", dependencies: [
      .product(name: "RexcCore", package: "rexc-apple"),
      .product(name: "RexcNodeAPI", package: "rexc-apple"),
    ], swiftSettings: [.define("REXC_NODE")]),
  ],
  swiftLanguageModes: [.v6]
)
