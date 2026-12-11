import Foundation
import RexCore
#if REX_NODE
import RexNodeAPI
#endif

// The same bodies as ../nodeswift/Sources/BenchNodeSwift/Bench.swift.

@RexRecord
public struct BenchState: Encodable {
  var bundleId: String?
  var frontmostBundleId: String?
  var role: String?
  var placeholder: String?
  var description: String?
  var focused: Bool = false
  var value: String?
  var windowOpen: Bool?
}

@RexRecord
public struct Tick {
  var index: Int = 0
  var label: String = ""
}

let sampleState = BenchState(
  bundleId: "com.example.launcher", frontmostBundleId: "com.example.launcher", role: "AXTextField",
  placeholder: "Search for apps and commands...", description: nil, focused: true, value: "hello", windowOpen: true)

func json<T: Encodable>(_ value: T) throws -> String {
  String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
}

@RexModule("Bench")
public final class Bench {
  @Rex func add(a: Int, b: Int) -> Int { a + b }
  @Rex func echo(_ text: String) -> String { text }
  @Rex func asyncNoop() async -> Bool { true }
  @Rex func asyncEcho(_ text: String) async -> String { text }
  /// On the main actor, as NodeSwift's `mainActorPromise { true }`: its task starts there (no global-executor hop).
  @MainActor @Rex func onMain() async -> Bool { true }
  @Rex func stateJSON() throws -> String { try json(sampleState) }
  @Rex func stateRecord() -> BenchState { sampleState }
  @Event var tick: (Tick) -> Void

  /// `count` events from another thread; JavaScript counts them.
  @Rex func emitTicks(count: Int) {
    Thread.detachNewThread {
      for index in 0..<count { self.tick(Tick(index: index, label: "tick")) }
    }
  }
}
