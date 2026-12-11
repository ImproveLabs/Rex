// swift-tools-version: 6.0
// A package that has its own `CNodeAPI` module, as every NodeSwift add-on does (node-swift's C target is named
// CNodeAPI), and also depends on Rex's Node half. SwiftPM refuses two modules of one name in a package graph, so this
// builds only because Rex's C module is `RexCNodeAPI` (`__tests__/names.test.ts` builds it).
import PackageDescription

let package = Package(
  name: "RexNameClash",
  platforms: [.macOS(.v15)],
  dependencies: [
    .package(path: "../../../rex-apple"),
  ],
  targets: [
    .systemLibrary(name: "CNodeAPI", path: "Sources/CNodeAPI"),
    .target(
      name: "Both",
      dependencies: ["CNodeAPI", .product(name: "RexNodeAPI", package: "rex-apple")],
      swiftSettings: [.define("REX_NODE")]
    ),
  ],
  swiftLanguageModes: [.v6]
)
