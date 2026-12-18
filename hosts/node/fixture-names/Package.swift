// swift-tools-version: 6.0
// A package that has its own `CNodeAPI` module, as every NodeSwift add-on does (node-swift's C target is named
// CNodeAPI), and also depends on Rexc's Node half. SwiftPM refuses two modules of one name in a package graph, so this
// builds only because Rexc's C module is `RexcCNodeAPI` (`__tests__/names.test.ts` builds it).
import PackageDescription

let package = Package(
  name: "RexcNameClash",
  platforms: [.macOS(.v15)],
  dependencies: [
    .package(path: "../../../rexc-apple"),
  ],
  targets: [
    .systemLibrary(name: "CNodeAPI", path: "Sources/CNodeAPI"),
    .target(
      name: "Both",
      dependencies: ["CNodeAPI", .product(name: "RexcNodeAPI", package: "rexc-apple")],
      swiftSettings: [.define("REXC_NODE")]
    ),
  ],
  swiftLanguageModes: [.v6]
)
