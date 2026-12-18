import Foundation
import RexcCore
#if REXC_NODE
import RexcNodeAPI
#endif

// The same bodies as ../nodeswift/Sources/BenchNodeSwift/Bench.swift. The module is declared in `bench/rexc/rust`.

let sampleState = BenchState(
  bundleId: "com.example.launcher", frontmostBundleId: "com.example.launcher", role: "AXTextField",
  placeholder: "Search for apps and commands...", description: nil, focused: true, value: "hello", windowOpen: true)

/// The JSON NodeSwift's benchmark returns: `BenchState`'s fields, as `JSONEncoder` writes them.
private struct StateJSON: Encodable {
  var bundleId: String?
  var frontmostBundleId: String?
  var role: String?
  var placeholder: String?
  var description: String?
  var focused: Bool
  var value: String?
  var windowOpen: Bool?

  init(_ state: BenchState) {
    bundleId = state.bundleId
    frontmostBundleId = state.frontmostBundleId
    role = state.role
    placeholder = state.placeholder
    description = state.description
    focused = state.focused
    value = state.value
    windowOpen = state.windowOpen
  }
}

@RexcModule
public final class Bench: BenchSpec {
  public func add(a: Int, b: Int) -> Int { a + b }
  public func echo(text: String) -> String { text }
  public func asyncNoop() async -> Bool { true }
  public func asyncEcho(text: String) async -> String { text }
  /// On the main actor, as NodeSwift's `mainActorPromise { true }`: its task starts there (no global-executor hop).
  @MainActor public func onMain() async -> Bool { true }
  public func stateJSON() throws -> String {
    String(decoding: try JSONEncoder().encode(StateJSON(sampleState)), as: UTF8.self)
  }
  public func stateRecord() -> BenchState { sampleState }

  /// `count` events from another thread; JavaScript counts them.
  public func emitTicks(count: Int) {
    Thread.detachNewThread {
      for index in 0..<count { self.tick(Tick(index: index, label: "tick")) }
    }
  }
}
