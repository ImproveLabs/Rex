// swift-tools-version: 6.3

import PackageDescription

// An app-shaped Mac build of Rexc without Expo: Swift owns `main` (`MacApp`), Rexc modules live in the
// executable and in a separate library target (`MacAppModules`), and a Rust staticlib
// (`rust/`, crate `mac_app_rust`) calls them through the code that rexc-apple-codegen generated from
// the manifest. `scripts/check-mac-app.mjs` builds the staticlib first, then this package.
//
// The staticlib is linked through the C target `MacAppRust`: its header declares the functions Rust
// exports to Swift, and its linker settings add the library. `unsafeFlags` is fine here because this
// is a root package; a published package would ship the staticlib as a binary target (XCFramework).
// `REXC_SWIFT_LANGUAGE_MODE=5` builds every target of the example in Swift 5 mode (`scripts/check-swift5.mjs`).
let languageMode: SwiftLanguageMode = Context.environment["REXC_SWIFT_LANGUAGE_MODE"] == "5" ? .v5 : .v6
let rustLibraryDirectory = Context.packageDirectory + "/crates/target/release"

let package = Package(
  name: "mac-app",
  platforms: [.macOS(.v15)],
  dependencies: [
    .package(name: "rexc-apple", path: "../.."),
  ],
  targets: [
    .target(
      name: "MacAppModules",
      dependencies: [.product(name: "RexcCore", package: "rexc-apple")]
    ),
    .target(
      name: "MacAppRust",
      linkerSettings: [
        .unsafeFlags(["-L", rustLibraryDirectory]),
        .linkedLibrary("mac_app_rust"),
      ]
    ),
    .executableTarget(
      name: "MacApp",
      dependencies: ["MacAppModules", "MacAppRust", .product(name: "RexcCore", package: "rexc-apple")]
    ),
  ],
  swiftLanguageModes: [languageMode]
)
