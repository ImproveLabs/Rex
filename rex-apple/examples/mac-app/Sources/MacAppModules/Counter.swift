import RexCore
import Synchronization

/// The payload of `Counter.ticked`.
@RexRecord
nonisolated public struct Tick {
  var value: Int = 0
  var label: String = ""
}

/// A Rex module in a library target. Rust calls it through the generated `Counter` type.
@RexModule
public final class Counter {
  private let value = Mutex(0)

  @Rex public func increment(by amount: Int) -> Int {
    let now = value.withLock { value -> Int in
      value += amount
      return value
    }
    ticked(Tick(value: now, label: "+\(amount)"))
    return now
  }

  @Rex public func current() -> Int {
    value.withLock { $0 }
  }

  @Rex public func describe(prefix: String) -> String {
    "\(prefix)\(current())"
  }

  @Rex public func settle(afterMs delay: Int) async throws -> String {
    try await Task.sleep(for: .milliseconds(delay))
    return "settled at \(current())"
  }

  @Event var ticked: (Tick) -> Void
}
