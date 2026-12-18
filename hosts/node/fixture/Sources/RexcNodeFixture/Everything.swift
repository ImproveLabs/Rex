import Foundation
import RexcCore
#if REXC_NODE
import RexcNodeAPI
#endif
import Synchronization

nonisolated public final class FixtureException: Exception, @unchecked Sendable {
  public override var reason: String { "The fixture failed on purpose" }
}

nonisolated public enum PlainError: Error, CustomStringConvertible {
  case broken
  public var description: String { "A plain Swift error" }
}

/// Every type, ABI, error and event path rexc-node supports (declared in `fixture/rust`).
@RexcModule
public final class Everything: EverythingSpec {
  private let state = Mutex(State())

  struct State {
    var counter = 0
    var cancellations = 0
    var hooks: [String] = []
  }

  public func tickObserved() { hook("start:tick") }
  public func tickUnobserved() { hook("stop:tick") }
  public func pingedObserved() { hook("start:pinged") }
  public func pingedUnobserved() { hook("stop:pinged") }

  private func hook(_ entry: String) {
    state.withLock { $0.hooks.append(entry) }
  }

  // MARK: Direct (C scalars through libffi)

  public func add(a: Int, b: Int) -> Int { a + b }

  public func noop() {}

  public func negate(value: Int8) -> Int8 { -value }

  public func wide(value: Int) -> Int { value &* 2 }

  public func unsignedMax() -> UInt64 { UInt64.max }

  public func isPositive(value: Double) -> Bool { value > 0 }

  public func half(value: Float) -> Float { value / 2 }

  public func flip(value: Bool) -> Bool { !value }

  /// Eight scalar arguments of eight types, more than fit in registers with the instance pointer.
  public func mix(a: Int8, b: UInt8, c: Int16, d: UInt16, e: Int32, f: UInt32, i: Float, j: Double) -> Double {
    Double(a) + Double(b) + Double(c) + Double(d) + Double(e) + Double(f) + Double(i) + j
  }

  public func big() -> Int { 1 << 60 }

  public func increment() -> Int {
    state.withLock { state in
      state.counter += 1
      return state.counter
    }
  }

  // MARK: Buffer

  public func echo(text: String) -> String { text }

  public func reversed(data: Data) -> Data { Data(data.reversed()) }

  public func child(url: URL, name: String) -> URL { url.appendingPathComponent(name) }

  public func later(date: Date, seconds: Double) -> Date { date.addingTimeInterval(seconds) }

  public func maybe(value: Int?) -> Int? { value.map { $0 * 10 } }

  public func sorted(values: [Int]) -> [Int] { values.sorted() }

  public func unique(values: [String]) -> [String] { Array(Set(values)).sorted() }

  public func counts(words: [String]) -> [String: Int] {
    words.reduce(into: [:]) { $0[$1, default: 0] += 1 }
  }

  public func nested(value: [String: [Kind?]]) -> [String: [Kind?]] { value }

  public func roundTrip(shape: Shape) -> Shape { shape }

  public func kind(raw: String) -> Kind? { Kind(rawValue: raw) }

  public func bigInt64() -> Int { 1 << 60 }

  public func optionalTail(first: String, second: String?, third: Int?) -> String {
    "\(first)|\(second ?? "nil")|\(third.map(String.init) ?? "nil")"
  }

  public func fail(code: String, message: String) throws -> String {
    throw Exception(name: "Fixture", description: message, code: code)
  }

  public func failTyped() throws -> Int { throw FixtureException() }

  public func failPlain() throws { throw PlainError.broken }

  // MARK: Getters

  public var version: String { "1.0" }

  public var counter: Int { state.withLock { $0.counter } }

  public var cancellations: Int { state.withLock { $0.cancellations } }

  public var hooks: [String] { state.withLock { $0.hooks } }

  // MARK: Async

  public func delay(ms: Int) async throws -> Int {
    try await Task.sleep(for: .milliseconds(ms))
    return ms
  }

  public func asyncEcho(text: String) async -> String { text }

  public func asyncNoop() async {}

  public func asyncFail(code: String) async throws -> String {
    throw Exception(name: "Fixture", description: "async failure", code: code)
  }

  /// Sleeps until cancelled; counts the cancellation.
  public func waitForCancel() async throws -> Bool {
    do {
      try await Task.sleep(for: .seconds(600))
      return false
    } catch {
      state.withLock { $0.cancellations += 1 }
      throw error
    }
  }

  /// Hops to the main actor and back, like a member that touches the UI. Needs a run loop on the main thread.
  public func onMain() async -> Bool {
    await MainActor.run { Thread.isMainThread }
  }

  // MARK: Events

  /// Sends `count` ticks, on this thread or on a background thread (asynchronously).
  public func emitTicks(count: Int, fromBackground: Bool) {
    if fromBackground {
      let module = self
      Thread.detachNewThread {
        for index in 0..<count { module.tick(Tick(index: index, label: "t\(index)")) }
      }
    } else {
      for index in 0..<count { tick(Tick(index: index, label: "t\(index)")) }
    }
  }

  public func ping() { pinged() }
}

/// A second module in the same library, named `Counter`.
@RexcModule
public final class CounterModule: CounterSpec {
  private let value = Mutex(0)

  public func increment(step: Int) -> Int {
    value.withLock {
      $0 += step
      return $0
    }
  }

  public var current: Int { value.withLock { $0 } }
}
