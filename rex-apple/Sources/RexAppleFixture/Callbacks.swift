import Foundation
import RexCore
#if REX_NODE
import RexNodeAPI
#endif
import Synchronization

/// A module whose members take closures, which Rust passes (`tests/closures.rs`) and JavaScript passes as functions.
@RexModule
public final class Callbacks {
  private let stored = Mutex<(@Sendable (String) throws -> String)?>(nil)

  /// Calls the closure inline for each item.
  @Rex func map(_ items: [String], with transform: (String) throws -> String) throws -> [String] {
    try items.map(transform)
  }

  /// A record through the closure, both ways.
  @Rex func adjust(_ item: ClipItem, with change: (ClipItem, Int) throws -> ClipItem) throws -> ClipItem {
    try change(item, 1)
  }

  /// A closure that returns nothing and can't throw: a failure of the Rust closure is ignored.
  @Rex func count(to limit: Int, report: (Int) -> Void) {
    for value in 1...max(limit, 1) {
      report(value)
    }
  }

  /// Keeps the closure for later calls, from any thread.
  @Rex func store(_ transform: @escaping @Sendable (String) throws -> String) {
    stored.withLock { $0 = transform }
  }

  @Rex func callStored(_ text: String) throws -> String {
    guard let transform = stored.withLock({ $0 }) else {
      throw RexFixtureError.nothingStored
    }
    return try transform(text)
  }

  @Rex func releaseStored() {
    stored.withLock { $0 = nil }
  }

  /// Calls the closure `times` times, feeding each result into the next call (the benchmark).
  @Rex func iterate(_ times: Int, from start: Int, step: (Int) throws -> Int) throws -> Int {
    // A while loop: a debug build allocates for a Range iterator, and the benchmark counts allocations.
    var value = start
    var index = 0
    while index < times {
      value = try step(value)
      index += 1
    }
    return value
  }

  /// An async closure: Rust runs its future.
  @Rex func mapAsync(_ text: String, with transform: @Sendable (String) async throws -> String) async throws -> String {
    try await transform(text) + "!"
  }

  /// A closure of eight arguments, the most a closure parameter takes, of several kinds.
  @Rex func spread(_ join: (Int32, Int, Double, Bool, String, Float, [Int32], Data) throws -> String) throws -> String {
    try join(1, 2, 3.5, true, "five", 6.5, [7], Data([8, 9]))
  }

  /// A closure of every primitive kind: Swift calls it with its values in 64-bit slots, nothing encoded or allocated.
  @Rex func mix(_ times: Int, _ f: (Int32, Int64, Float, Double, Bool) throws -> Double) throws -> Double {
    var total = 0.0
    var index = 0
    while index < times {
      total += try f(-3, Int64.min + 1, -1.5, 2.25, index % 2 == 0)
      index += 1
    }
    return total
  }

  /// A plain member that the closures call back into.
  @Rex func twice(_ value: Int) -> Int {
    value * 2
  }
}

nonisolated enum RexFixtureError: Error {
  case nothingStored
}
