// swift-tools-version: 6.2

import CompilerPluginSupport
import PackageDescription

// Rex for Apple platforms: the macros `@RexModule`, `@Rex` and `@RexRecord` (which run Expo's own
// macro implementations from `../apple` for the JavaScript half and add the Rust half), the runtime
// library RexCore that the Rust half calls, and the scanner that writes the manifest Rust's code
// generator reads. Nothing here depends on expo-modules-core, React Native or a JavaScript engine;
// the Expo half compiles only where expo-modules-core is present (see `RexCore/RexExpo.swift`).
let swiftSyntax: [Target.Dependency] = [
  .product(name: "SwiftSyntax", package: "swift-syntax"),
  .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
  .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
  .product(name: "SwiftDiagnostics", package: "swift-syntax"),
  .product(name: "SwiftParser", package: "swift-syntax"),
  .product(name: "SwiftIfConfig", package: "swift-syntax"),
]

let package = Package(
  name: "rex-apple",
  platforms: [.macOS(.v15), .iOS(.v18)],
  products: [
    .library(name: "RexCore", targets: ["RexCore"]),
    .library(name: "RexAppleFixture", type: .dynamic, targets: ["RexAppleFixture"]),
    .executable(name: "rex-apple-scan", targets: ["RexAppleScan"]),
    // The Node half. A module library that depends on it is a Node-API add-on.
    .library(name: "RexNodeAPI", targets: ["RexNodeAPI"]),
  ],
  dependencies: [
    .package(path: "../apple"),
    .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "604.0.0"),
  ],
  targets: [
    .target(
      name: "RexMacrosCore",
      dependencies: [
        .product(name: "ExpoModulesMacrosCore", package: "apple"),
        .product(name: "_SwiftCompilerPluginMessageHandling", package: "swift-syntax"),
      ] + swiftSyntax
    ),
    .macro(
      name: "RexMacros",
      dependencies: ["RexMacrosCore", .product(name: "SwiftCompilerPlugin", package: "swift-syntax")] + swiftSyntax
    ),
    .target(name: "RexCoreC"),
    .target(name: "RexCore", dependencies: ["RexCoreC", "RexMacros"]),
    .executableTarget(name: "RexAppleScan", dependencies: ["RexMacrosCore"] + swiftSyntax),
    // A module that the Rust end-to-end tests call (`rust/rex-apple-fixture`).
    .target(name: "RexAppleFixture", dependencies: ["RexCore"]),
    // Node-API's C headers (vendored from Node 26.15.0, MIT) and the Node half's runtime and conversions. The target is
    // `RexCNodeAPI`, not `CNodeAPI`, so that a package graph with node-swift (which vendors the same headers as
    // `CNodeAPI`) resolves. Node-API's functions are found in the process that loads the add-on.
    .systemLibrary(name: "RexCNodeAPI"),
    .target(
      name: "RexNodeAPI",
      dependencies: ["RexCNodeAPI", "RexCore"],
      linkerSettings: [.unsafeFlags(["-Xlinker", "-undefined", "-Xlinker", "dynamic_lookup"])]
    ),
    .testTarget(name: "RexCoreTests", dependencies: ["RexCore"]),
    .testTarget(
      name: "RexMacrosTests",
      dependencies: [
        "RexMacrosCore",
        .product(name: "ExpoModulesMacrosCore", package: "apple"),
        .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
        .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
      ] + swiftSyntax,
      exclude: ["superset-report.txt"]
    ),
  ],
  swiftLanguageModes: [.v6]
)
