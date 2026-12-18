// swift-tools-version: 6.2

// The benchmark library as a NodeSwift add-on, as NodeSwift add-ons are commonly built (NodeSwift 1.5.1,
// promises through a NodeAsyncQueue, settled by a mainActorPromise helper). Same Swift bodies as
// ../rexc.
import PackageDescription

let package = Package(
  name: "BenchNodeSwift",
  platforms: [.macOS(.v15)],
  products: [.library(name: "BenchNodeSwift", type: .dynamic, targets: ["BenchNodeSwift"])],
  dependencies: [.package(url: "https://github.com/kabiroberai/node-swift.git", exact: "1.5.1")],
  targets: [
    .target(name: "BenchNodeSwift", dependencies: [
      .product(name: "NodeAPI", package: "node-swift"),
      .product(name: "NodeModuleSupport", package: "node-swift"),
    ]),
  ],
  swiftLanguageModes: [.v6]
)
