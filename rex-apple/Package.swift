// swift-tools-version: 6.3

import CompilerPluginSupport
import Foundation
import PackageDescription

// Rex for Apple platforms: the macros expand the generated Swift Specs into bindings for Rust
// and JavaScript. RexCore implements the runtime and RexNodeAPI supplies the optional Node half.
// The Expo bindings compile where expo-modules-core is present (see RexCore/RexExpo.swift).
let swiftSyntax: [Target.Dependency] = [
  .product(name: "SwiftSyntax", package: "swift-syntax"),
  .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
  .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
  .product(name: "SwiftDiagnostics", package: "swift-syntax"),
  .product(name: "SwiftParser", package: "swift-syntax"),
  .product(name: "SwiftIfConfig", package: "swift-syntax"),
]

// The language mode of the fixture: `REX_SWIFT_LANGUAGE_MODE=5` builds it in Swift 5 mode, so Rex's macros expand
// into Swift 5 code, as in a consumer target that sets `.swiftLanguageMode(.v5)`; `scripts/check-swift5.mjs` runs the
// Rust end-to-end tests against that build. RexCore and the macros build in Swift 6 mode either way, as they do in a
// consumer's package graph.
let fixtureLanguageMode: SwiftLanguageMode = Context.environment["REX_SWIFT_LANGUAGE_MODE"] == "5" ? .v5 : .v6

// Expo's macros, from `repos.gen/expo-modules-macros`: the `repos/expo-modules-macros` submodule with Rex's codemods
// applied (`packages/dev/improve/rex/configs/patching`). `vp install` at the repository root writes it.
let expoModulesMacros = Context.packageDirectory + "/../repos.gen/expo-modules-macros"
if !FileManager.default.fileExists(atPath: expoModulesMacros + "/Package.swift") {
  fatalError(
    "\(expoModulesMacros) is missing. Run `git submodule update --init` and `vp install` at the repository root.")
}

let package = Package(
  name: "rex-apple",
  platforms: [.macOS(.v15), .iOS(.v18)],
  products: [
    .library(name: "RexCore", targets: ["RexCore"]),
    .library(name: "RexAppleFixture", type: .dynamic, targets: ["RexAppleFixture"]),
    // The Node half. A module library that depends on it is a Node-API add-on.
    .library(name: "RexNodeAPI", targets: ["RexNodeAPI"]),
  ],
  dependencies: [
    .package(path: "../repos.gen/expo-modules-macros"),
    .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "604.0.0"),
  ],
  targets: [
    .target(
      name: "RexMacrosCore",
      dependencies: [
        .product(name: "ExpoModulesMacrosCore", package: "expo-modules-macros"),
        .product(name: "_SwiftCompilerPluginMessageHandling", package: "swift-syntax"),
      ] + swiftSyntax
    ),
    .macro(
      name: "RexMacros",
      dependencies: ["RexMacrosCore", .product(name: "SwiftCompilerPlugin", package: "swift-syntax")] + swiftSyntax
    ),
    .target(name: "RexCoreC"),
    .target(name: "RexCore", dependencies: ["RexCoreC", "RexMacros"]),
    // A module that the Rust end-to-end tests call (`rust/rex-apple-fixture`).
    .target(
      name: "RexAppleFixture",
      dependencies: ["RexCore"],
      swiftSettings: [.swiftLanguageMode(fixtureLanguageMode)]
    ),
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
        .product(name: "ExpoModulesMacrosCore", package: "expo-modules-macros"),
        .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax"),
        .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax"),
      ] + swiftSyntax,
      exclude: ["superset-report.txt"]
    ),
  ],
  swiftLanguageModes: [.v6]
)
