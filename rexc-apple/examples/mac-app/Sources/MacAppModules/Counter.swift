import RexcCore
import Synchronization

/// A Rexc module in a library target. Rust calls it through the `Counter` that `#[rexc::module]` generates.
@RexcModule
public final class Counter: CounterSpec {
  private let value = Mutex(0)

  public func increment(amount: Int) -> Int {
    let now = value.withLock { value -> Int in
      value += amount
      return value
    }
    ticked(Tick(value: now, label: "+\(amount)"))
    return now
  }

  public func current() -> Int {
    value.withLock { $0 }
  }

  public func describe(prefix: String) -> String {
    "\(prefix)\(current())"
  }

  public func settle(delayMs: Int) async throws -> String {
    try await Task.sleep(for: .milliseconds(delayMs))
    return "settled at \(current())"
  }
}
