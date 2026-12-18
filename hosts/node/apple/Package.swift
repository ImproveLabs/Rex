// swift-tools-version: 6.3

import PackageDescription

// Rex for Swift Package Manager, as installed from npm (`node_modules/@improvelabs/rexc/apple`). It has the runtime
// (RexCore) and the Node half (RexNodeAPI) but not the macros' sources: the macros are the prebuilt plugin
// `bin/RexMacros`, so a package that depends on this one builds with
//
//   swift build -Xswiftc -load-plugin-executable -Xswiftc <this directory>/bin/RexMacros#RexMacros
//
// A dependency by path: `.package(path: "node_modules/@improvelabs/rexc/apple")`, whose products are
// `.product(name: "RexCore", package: "apple")` and `.product(name: "RexNodeAPI", package: "apple")`.
let package = Package(
  name: "rex-apple",
  platforms: [.macOS(.v15), .iOS(.v18)],
  products: [
    .library(name: "RexCore", targets: ["RexCore"]),
    // The Node half. A module library that depends on it is a Node-API add-on.
    .library(name: "RexNodeAPI", targets: ["RexNodeAPI"]),
  ],
  targets: [
    .target(name: "RexCoreC", path: "RexCoreC"),
    .target(name: "RexCore", dependencies: ["RexCoreC"], path: "RexCore"),
    // Node-API's C headers, vendored from Node 26.15.0 (MIT). Node-API's functions are found in the process that
    // loads the add-on.
    .systemLibrary(name: "RexCNodeAPI", path: "RexCNodeAPI"),
    .target(
      name: "RexNodeAPI",
      dependencies: ["RexCNodeAPI", "RexCore"],
      path: "RexNodeAPI",
      linkerSettings: [.unsafeFlags(["-Xlinker", "-undefined", "-Xlinker", "dynamic_lookup"])]
    ),
  ],
  swiftLanguageModes: [.v6]
)
