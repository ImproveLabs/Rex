import Dispatch
import Foundation
import RexCore
import Synchronization
import Testing

/// How many times `SlowStart.init` ran in this process.
nonisolated let slowStartInits = Atomic<Int>(0)

/// A module whose `init` takes long enough for threads that ask for it at once to overlap.
@RexModule
public final class SlowStart {
  public init() {
    slowStartInits.add(1, ordering: .sequentiallyConsistent)
    Thread.sleep(forTimeInterval: 0.05)
  }

  @Rex func ping() -> Int { 1 }
}

@Suite("RexRegistry")
struct RegistryTests {
  @Test
  func `A module's init runs once when many threads ask for it first at the same time`() {
    let identities = Mutex<Set<ObjectIdentifier>>([])
    DispatchQueue.concurrentPerform(iterations: 32) { _ in
      let instance = RexRegistry.shared.instance(of: SlowStart.self)
      _ = identities.withLock { $0.insert(ObjectIdentifier(instance)) }
    }
    #expect(slowStartInits.load(ordering: .sequentiallyConsistent) == 1)
    #expect(identities.withLock { $0.count } == 1)
    #expect(RexRegistry.shared.creationCount(of: SlowStart.self) == 1)
  }
}
