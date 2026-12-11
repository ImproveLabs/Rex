// swift-tools-version: 6.2

// The test libraries of the Node host. Each is a @RexModule library that depends on RexNodeAPI, so it is also a
// Node-API add-on that Bun and Node load directly:
//
// - RexNodeFixture: two @RexModule classes that cover every type, ABI, error and event path of the Node half.
// - RexAppleFixtureNode: the Rust end-to-end fixture of rex-apple (`Sources/RexAppleFixtureNode` links to
//   `rex-apple/Sources/RexAppleFixture`), built again with its Node half, so that one module source is checked from
//   Rust and from Bun and Node.
//
// It depends on Rex by path and links no NodeSwift and no Expo.
import PackageDescription

let package = Package(
  name: "RexNodeFixture",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "RexNodeFixture", type: .dynamic, targets: ["RexNodeFixture"]),
    .library(name: "RexAppleFixtureNode", type: .dynamic, targets: ["RexAppleFixtureNode"]),
  ],
  dependencies: [
    .package(path: "../../../rex-apple"),
  ],
  targets: [
    .target(
      name: "RexNodeFixture",
      dependencies: [
        .product(name: "RexCore", package: "rex-apple"),
        .product(name: "RexNodeAPI", package: "rex-apple"),
      ],
      swiftSettings: [.define("REX_NODE")]
    ),
    .target(
      name: "RexAppleFixtureNode",
      dependencies: [
        .product(name: "RexCore", package: "rex-apple"),
        .product(name: "RexNodeAPI", package: "rex-apple"),
      ],
      swiftSettings: [.define("REX_NODE")]
    ),
  ],
  swiftLanguageModes: [.v6]
)
