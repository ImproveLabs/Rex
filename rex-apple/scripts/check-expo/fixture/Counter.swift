// A `@RexModule` that subclasses Expo's `Module`, as most existing Expo modules do: only the attribute differs from
// an `@ExpoModule` class. Built only by `check-expo.mjs` (with expo-modules-core); `tests/expo_subclass.rs` drives it.
import RexCore
import Synchronization

@RexModule
public class Counter: Module {
  private let state = Mutex(State())

  struct State {
    var value = 0
    var hooks: [String] = []
  }

  @Event var changed: (Int) -> Void

  @Rex func increment(by amount: Int) -> Int {
    let value = state.withLock { state in
      state.value += amount
      return state.value
    }
    changed(value)
    return value
  }

  @Rex func value() -> Int {
    state.withLock { $0.value }
  }

  @Rex func hooks() -> [String] {
    state.withLock { $0.hooks }
  }

  @Rex func clearHooks() {
    state.withLock { $0.hooks.removeAll() }
  }

  /// Whether Expo attached an app context to the instance (`BaseModule.appContext`).
  @Rex func hasAppContext() -> Bool {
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
