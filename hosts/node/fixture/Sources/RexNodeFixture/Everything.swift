import Foundation
import RexCore
#if REX_NODE
import RexNodeAPI
#endif
import Synchronization

nonisolated public enum Kind: String, Sendable, RexEnum {
  case circle
  case square = "the-square"
}

@RexRecord
nonisolated public struct Point {
  var x: Double = 0
  var y: Double = 0
}

@RexRecord
nonisolated public struct Shape {
  var name: String = ""
  var kind: Kind = .circle
  var origin: Point = Point()
  var corners: [Point] = []
  var label: String? = nil
  var weight: Float = 0
  var id: Int64 = 0
  var tags: Set<String> = []
  var attributes: [String: Int] = [:]
  var payload: Data = Data()
  var created: Date = Date(timeIntervalSince1970: 0)
  var link: URL? = nil
}

@RexRecord
nonisolated public struct Tick {
  var index: Int = 0
  var label: String = ""
}

nonisolated public final class FixtureException: Exception, @unchecked Sendable {
  public override var reason: String { "The fixture failed on purpose" }
}

nonisolated public enum PlainError: Error, CustomStringConvertible {
  case broken
  public var description: String { "A plain Swift error" }
}

/// Every type, ABI, error and event path rex-node supports.
@RexModule
public final class Everything {
  private let state = Mutex(State())

  struct State {
    var counter = 0
    var cancellations = 0
    var hooks: [String] = []
  }

  public func didStartListening(event: String) {
    state.withLock { $0.hooks.append("start:\(event)") }
  }

  public func didStopListening(event: String) {
    state.withLock { $0.hooks.append("stop:\(event)") }
  }

  // MARK: Direct (C scalars through libffi)

  @Rex func add(a: Int, b: Int) -> Int { a + b }

  @Rex func noop() {}

  @Rex func negate(_ value: Int8) -> Int8 { -value }

  @Rex func wide(_ value: Int64) -> Int64 { value &* 2 }

  @Rex func unsignedMax() -> UInt64 { UInt64.max }

  @Rex func isPositive(_ value: Double) -> Bool { value > 0 }

  @Rex func half(_ value: Float) -> Float { value / 2 }

  @Rex func flip(_ value: Bool) -> Bool { !value }

  /// Ten scalar arguments of eight types, more than fit in registers with the instance pointer.
  @Rex func mix(
    a: Int8, b: UInt8, c: Int16, d: UInt16, e: Int32, f: UInt32, g: Int64, h: UInt64, i: Float, j: Double, k: Bool
  ) -> Double {
    Double(a) + Double(b) + Double(c) + Double(d) + Double(e) + Double(f) + Double(g) + Double(h) + Double(i) + j
      + (k ? 1000 : 0)
  }

  @Rex func big() -> Int { 1 << 60 }

  @Rex func increment() -> Int {
    state.withLock { state in
      state.counter += 1
      return state.counter
    }
  }

  // MARK: Buffer

  @Rex func echo(_ text: String) -> String { text }

  @Rex func reversed(_ data: Data) -> Data { Data(data.reversed()) }

  @Rex func child(of url: URL, named name: String) -> URL { url.appendingPathComponent(name) }

  @Rex func later(_ date: Date, seconds: Double) -> Date { date.addingTimeInterval(seconds) }

  @Rex func maybe(_ value: Int?) -> Int? { value.map { $0 * 10 } }

  @Rex func sorted(_ values: [Int]) -> [Int] { values.sorted() }

  @Rex func unique(_ values: Set<String>) -> Set<String> { values }

  @Rex func counts(_ words: [String]) -> [String: Int] {
    words.reduce(into: [:]) { $0[$1, default: 0] += 1 }
  }

  @Rex func nested(_ value: [String: [Kind?]]) -> [String: [Kind?]] { value }

  @Rex func roundTrip(_ shape: Shape) -> Shape { shape }

  @Rex func kind(named raw: String) -> Kind? { Kind(rawValue: raw) }

  @Rex func bigInt64() -> Int64 { 1 << 60 }

  @Rex func optionalTail(_ first: String, _ second: String?, _ third: Int?) -> String {
    "\(first)|\(second ?? "nil")|\(third.map(String.init) ?? "nil")"
  }

  @Rex func fail(code: String, message: String) throws -> String {
    throw Exception(name: "Fixture", description: message, code: code)
  }

  @Rex func failTyped() throws -> Int { throw FixtureException() }

  @Rex func failPlain() throws { throw PlainError.broken }

  // MARK: Getters

  @Rex var version: String { "1.0" }

  @Rex var counter: Int { state.withLock { $0.counter } }

  @Rex var failing: Int {
    get throws { throw FixtureException() }
  }

  @Rex var cancellations: Int { state.withLock { $0.cancellations } }

  @Rex var hooks: [String] { state.withLock { $0.hooks } }

  // MARK: Async

  @Rex func delay(ms: Int) async throws -> Int {
    try await Task.sleep(for: .milliseconds(ms))
    return ms
  }

  @Rex func asyncEcho(_ text: String) async -> String { text }

  @Rex func asyncNoop() async {}

  @Rex func asyncFail(code: String) async throws -> String {
    throw Exception(name: "Fixture", description: "async failure", code: code)
  }

  /// Sleeps until cancelled; counts the cancellation.
  @Rex func waitForCancel() async throws -> Bool {
    do {
      try await Task.sleep(for: .seconds(600))
      return false
    } catch {
      state.withLock { $0.cancellations += 1 }
      throw error
    }
  }

  /// Hops to the main actor and back, like a member that touches the UI. Needs a run loop on the main thread.
  @Rex func onMain() async -> Bool {
    await MainActor.run { Thread.isMainThread }
  }

  // MARK: Events

  @Event var tick: (Tick) -> Void

  @Event var onPing: () -> Void

  /// Sends `count` ticks, on this thread or on a background thread (asynchronously).
  @Rex func emitTicks(count: Int, fromBackground: Bool) {
    if fromBackground {
      let module = self
      Thread.detachNewThread {
        for index in 0..<count { module.tick(Tick(index: index, label: "t\(index)")) }
      }
    } else {
      for index in 0..<count { tick(Tick(index: index, label: "t\(index)")) }
    }
  }

  @Rex func ping() { onPing() }
}

/// A second module in the same library.
@RexModule("Counter")
public final class CounterModule {
  private let value = Mutex(0)

  @Rex func increment(by step: Int) -> Int {
    value.withLock {
      $0 += step
      return $0
    }
  }

  @Rex var current: Int { value.withLock { $0 } }
}
