import Foundation
import RexcCore
#if REXC_NODE
import RexcNodeAPI
#endif

/// Members isolated to the main actor (DESIGN.md, "Main actor"). An async one starts on the main actor at once,
/// with no job on the global executor first: Rust awaits it from any thread, and Bun or Node (which call from the main
/// thread) see it start in place. A sync one runs in place when its caller is on the main thread and fails naming
/// itself otherwise; Rust's generated API offers its async form first.
/// (`tests/main_actor.rs`, a test binary whose main thread runs the main queue; hosts/node `__tests__/cases.ts`.)
@RexcModule
public final class MainThread: MainThreadSpec {
  @MainActor private var title = "untitled"

  @MainActor public func isMainThread() async -> Bool {
    pthread_main_np() != 0
  }

  @MainActor public func setTitle(title: String) async -> String {
    let old = self.title
    self.title = title
    return old
  }

  @MainActor public func currentTitle() async -> String {
    title
  }

  @MainActor public func titleLength() async throws -> Int {
    try await Task.sleep(nanoseconds: 1_000_000)
    return title.count
  }

  /// Synchronous and on the main actor.
  @MainActor public func peekTitle() -> String {
    title
  }

  /// Blocks the threads of Swift's global (cooperative) executor until `releaseCooperativePool`: it starts tasks
  /// that wait on a semaphore until one doesn't start within 200 ms, and returns how many are blocked. While it holds,
  /// work that goes through the global executor can't run, so a `@MainActor` member that still completes went
  /// straight to the main actor.
  public func occupyCooperativePool() -> Int {
    var blocked = 0
    while blocked < 256 {
      let started = DispatchSemaphore(value: 0)
      Task.detached {
        started.signal()
        MainThread.holdThread()
      }
      guard started.wait(timeout: .now() + .milliseconds(200)) == .success else { break }
      blocked += 1
    }
    return blocked
  }

  /// Lets the tasks of `occupyCooperativePool` finish (and the one still queued behind them).
  public func releaseCooperativePool(blocked: Int) {
    for _ in 0...blocked { MainThread.poolGate.signal() }
  }

  private static let poolGate = DispatchSemaphore(value: 0)

  /// Blocks the calling thread on the gate (a synchronous function: semaphores are unavailable in async code).
  private static func holdThread() { poolGate.wait() }
}
