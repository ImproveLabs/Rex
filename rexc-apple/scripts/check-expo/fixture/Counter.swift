// A module that subclasses Expo's `Module`, as most existing Expo modules do, implementing the Spec generated from
// `rust/rexc-apple-fixture/expo`. Built only by `check-expo.mjs` (with expo-modules-core); `tests/expo_subclass.rs`
// drives it.
import RexcCore
import Synchronization

@RexcModule
public class Counter: Module, CounterSpec {
  private let state = Mutex(State())

  struct State {
    var value = 0
    var hooks: [String] = []
  }

  public func increment(amount: Int) -> Int {
    let value = state.withLock { state in
      state.value += amount
      return state.value
    }
    changed(value)
    return value
  }

  public func value() -> Int {
    state.withLock { $0.value }
  }

  public func hooks() -> [String] {
    state.withLock { $0.hooks }
  }

  public func clearHooks() {
    state.withLock { $0.hooks.removeAll() }
  }

  /// Whether Expo attached an app context to the instance (`BaseModule.appContext`).
  public func hasAppContext() -> Bool {
    appContext != nil
  }

  @JS func javaScriptOnly() -> String {
    "only JavaScript calls this"
  }

  public override func didStartListening(event: String) {
    state.withLock { $0.hooks.append("start:\(event)") }
  }

  public override func didStopListening(event: String) {
    state.withLock { $0.hooks.append("stop:\(event)") }
  }
}
