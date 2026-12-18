// swift-tools-version: 6.3

// The test libraries of the Node host. Each is a @RexcModule library that depends on RexcNodeAPI, so it is also a
// Node-API add-on that Bun and Node load directly:
//
// - RexcNodeFixture: two @RexcModule classes that cover every type, ABI, error and event path of the Node half.
// - RexcAppleFixtureNode: the Rust end-to-end fixture of rexc-apple (`Sources/RexcAppleFixtureNode` links to
//   `rexc-apple/Sources/RexcAppleFixture`), built again with its Node half, so that one module source is checked from
//   Rust and from Bun and Node.
//
// It depends on Rexc by path and links no NodeSwift and no Expo.
import PackageDescription

let package = Package(
  name: "RexcNodeFixture",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "RexcNodeFixture", type: .dynamic, targets: ["RexcNodeFixture"]),
    .library(name: "RexcAppleFixtureNode", type: .dynamic, targets: ["RexcAppleFixtureNode"]),
  ],
  dependencies: [
    .package(path: "../../../rexc-apple"),
  ],
  targets: [
    .target(
      name: "RexcNodeFixture",
      dependencies: [
        .product(name: "RexcCore", package: "rexc-apple"),
        .product(name: "RexcNodeAPI", package: "rexc-apple"),
      ],
      swiftSettings: [.define("REXC_NODE")]
    ),
    .target(
      name: "RexcAppleFixtureNode",
      dependencies: [
        .product(name: "RexcCore", package: "rexc-apple"),
        .product(name: "RexcNodeAPI", package: "rexc-apple"),
      ],
      swiftSettings: [.define("REXC_NODE")]
    ),
  ],
  swiftLanguageModes: [.v6]
)
