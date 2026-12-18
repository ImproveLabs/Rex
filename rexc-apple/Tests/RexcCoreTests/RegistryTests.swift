import Dispatch
import Foundation
import RexcCore
import Synchronization
import Testing

/// How many times `SlowStart.init` ran in this process.
nonisolated let slowStartInits = Atomic<Int>(0)

/// The Spec `rexc-codegen` would write for `#[rexc::module(swift = "SlowStart")] trait SlowStart { fn ping(&self) -> i64; }`.
@RexcSpec(name: "SlowStart", implementation: SlowStart.self, fingerprints: ["ping": "0000000000000001"], events: [], observed: [], rs: [])
nonisolated public protocol SlowStartSpec: RexcModuleSpec {
  func ping() throws -> Int
}

/// A module whose `init` takes long enough for threads that ask for it at once to overlap.
@RexcModule
public final class SlowStart: SlowStartSpec {
  public init() {
    slowStartInits.add(1, ordering: .sequentiallyConsistent)
    Thread.sleep(forTimeInterval: 0.05)
  }

  public func ping() -> Int { 1 }
}

@Suite("RexcRegistry")
struct RegistryTests {
  @Test
  func `A module's init runs once when many threads ask for it first at the same time`() {
    let identities = Mutex<Set<ObjectIdentifier>>([])
    DispatchQueue.concurrentPerform(iterations: 32) { _ in
      let instance = RexcRegistry.shared.instance(of: SlowStart.self)
      _ = identities.withLock { $0.insert(ObjectIdentifier(instance)) }
    }
    #expect(slowStartInits.load(ordering: .sequentiallyConsistent) == 1)
    #expect(identities.withLock { $0.count } == 1)
    #expect(RexcRegistry.shared.creationCount(of: SlowStart.self) == 1)
  }
}
