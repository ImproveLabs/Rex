import Dispatch
import Foundation
import RexcCore
import Synchronization
import Testing

/// What a Rust listener's context sees: whether a delivery is running, and whether the context was dropped while one
/// was. Rust's context is the boxed closure, so a drop during a delivery is a use after free.
final class ListenerProbe: Sendable {
  let delivering = Atomic<Int>(0)
  let deliveries = Atomic<Int>(0)
  let droppedDuringDelivery = Atomic<Bool>(false)
  let dropped = Atomic<Int>(0)
  let entered = DispatchSemaphore(value: 0)
  let release = DispatchSemaphore(value: 0)
}

private let deliver: rexc_event_fn = { context, _, _ in
  let probe = Unmanaged<ListenerProbe>.fromOpaque(context!).takeUnretainedValue()
  probe.delivering.add(1, ordering: .sequentiallyConsistent)
  probe.deliveries.add(1, ordering: .sequentiallyConsistent)
  probe.entered.signal()
  // Hold the delivery open until the test has called unsubscribe on another thread.
  _ = probe.release.wait(timeout: .now() + 5)
  probe.delivering.subtract(1, ordering: .sequentiallyConsistent)
}

private let dropListener: rexc_drop_fn = { context in
  let probe = Unmanaged<ListenerProbe>.fromOpaque(context!).takeUnretainedValue()
  if probe.delivering.load(ordering: .sequentiallyConsistent) > 0 {
    probe.droppedDuringDelivery.store(true, ordering: .sequentiallyConsistent)
  }
  probe.dropped.add(1, ordering: .sequentiallyConsistent)
}

@Suite("RexcEventDispatcher")
struct EventDispatcherTests {
  /// Before the fix, `unsubscribe` called the listener's drop at once, under a delivery that was still calling it
  /// (found in an early adopter's trial).
  @Test func `unsubscribe during a delivery drops the listener only after the delivery returns`() {
    let dispatcher = RexcEventDispatcher(module: "Probe")
    let probe = ListenerProbe()
    let context = Unmanaged.passRetained(probe).toOpaque()
    defer { Unmanaged<ListenerProbe>.fromOpaque(context).release() }
    let token = dispatcher.subscribe(event: "tick", context: context, callback: deliver, drop: dropListener)

    let delivery = Thread { dispatcher._emitToRust("tick") }
    delivery.start()
    #expect(probe.entered.wait(timeout: .now() + 5) == .success)

    // The delivery is running: unsubscribe from this thread must not drop the context under it.
    dispatcher.unsubscribe(token: token)
    #expect(probe.dropped.load(ordering: .sequentiallyConsistent) == 0)
    probe.release.signal()

    let deadline = Date().addingTimeInterval(5)
    while probe.dropped.load(ordering: .sequentiallyConsistent) == 0 && Date() < deadline {
      usleep(1000)
    }
    #expect(probe.dropped.load(ordering: .sequentiallyConsistent) == 1)
    let droppedDuringDelivery = probe.droppedDuringDelivery.load(ordering: .sequentiallyConsistent)
    #expect(!droppedDuringDelivery)

    // No delivery starts after unsubscribe returned.
    dispatcher._emitToRust("tick")
    #expect(probe.deliveries.load(ordering: .sequentiallyConsistent) == 1)
  }

  @Test func `unsubscribe with no delivery running drops the listener at once`() {
    let dispatcher = RexcEventDispatcher(module: "Probe")
    let probe = ListenerProbe()
    let context = Unmanaged.passRetained(probe).toOpaque()
    defer { Unmanaged<ListenerProbe>.fromOpaque(context).release() }
    let token = dispatcher.subscribe(event: "tick", context: context, callback: deliver, drop: dropListener)
    dispatcher.unsubscribe(token: token)
    #expect(probe.dropped.load(ordering: .sequentiallyConsistent) == 1)
    #expect(dispatcher.listenerCounts(event: "tick").rust == 0)
  }
}
