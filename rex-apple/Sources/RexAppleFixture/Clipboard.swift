import Foundation
import RexCore
#if REX_NODE
import RexNodeAPI
#endif
import Synchronization

#if canImport(ExpoModulesCore)
import ExpoModulesCore
#endif

nonisolated public final class ClipboardEmptyException: Exception, @unchecked Sendable {
  public override var reason: String { "The clipboard is empty" }
}

/// The module that the Rust end-to-end tests call. Its state lives behind a lock, since Rust calls
/// it from any thread.
@RexModule
public final class Clipboard: ClipboardSpec {
  private let state = Mutex(State())

  struct State {
    var text: String? = nil
    var items: [ClipItem] = []
    var changes = 0
    var cancellations = 0
  }

  // Hooks fire from the one listener count that Rust and JavaScript share.
  public let hookLog = Mutex<[String]>([])

  public func changedObserved() {
    hookLog.withLock { $0.append("start:changed") }
  }

  public func changedUnobserved() {
    hookLog.withLock { $0.append("stop:changed") }
  }

  public func clearedObserved() {
    hookLog.withLock { $0.append("start:cleared") }
  }

  public func clearedUnobserved() {
    hookLog.withLock { $0.append("stop:cleared") }
  }

  public func add(a: Int, b: Int) -> Int {
    a + b
  }

  public func scale(value: Double, factor: Float) -> Double {
    value * Double(factor)
  }

  public func read() -> String? {
    state.withLock { $0.text }
  }

  public func write(text: String) {
    let count = state.withLock { state -> Int in
      state.text = text
      state.changes += 1
      return state.changes
    }
    changed(ClipboardChange(text: text, count: count))
  }

  public func echo(text: String) -> String {
    text
  }

  public func roundTrip(item: ClipItem) -> ClipItem {
    item
  }

  public func noop() {}

  public func store(item: ClipItem) -> Int {
    state.withLock { state in
      state.items.append(item)
      return state.items.count
    }
  }

  public func items(tag: String?) -> [ClipItem] {
    state.withLock { state in
      state.items.filter { tag == nil || $0.tags.contains(tag!) }
    }
  }

  public func format(text: String) -> ClipFormat {
    text.hasPrefix("<") ? .rich : .plain
  }

  public func mustRead() throws -> String {
    guard let text = state.withLock({ $0.text }) else {
      throw ClipboardEmptyException()
    }
    return text
  }

  public func pick(delayMs: Int) async throws -> String {
    do {
      try await Task.sleep(for: .milliseconds(delayMs))
    } catch {
      state.withLock { $0.cancellations += 1 }
      throw error
    }
    guard let text = state.withLock({ $0.text }) else {
      throw Exception(name: "NothingToPick", description: "Nothing to pick", code: "ERR_NOTHING_TO_PICK")
    }
    return text
  }

  public func clear() async {
    state.withLock { $0.text = nil }
  }

  public var ready: Bool { true }

  public var changeCount: Int { state.withLock { $0.changes } }

  /// How many `pick` calls were cancelled while they waited.
  public var cancellations: Int { state.withLock { $0.cancellations } }

  /// The hooks in the order the shared listener count called them.
  public var hooks: [String] { hookLog.withLock { $0 } }

  /// For the tests of the listener count in a build without JavaScript: reports a JavaScript
  /// listener as the Expo adapter does.
  public func simulateJavaScriptListener(event: String, listening: Bool) {
    _rexEvents.javaScriptListening(event: event, listening)
  }

  /// Sends `cleared` (an event without a payload).
  public func clearAndNotify() {
    state.withLock { $0.text = nil }
    cleared()
  }

  #if canImport(ExpoModulesCore)
  // JavaScript only: it takes a JavaScript value, which has no meaning in Rust.
  @JS func describe(value: borrowing JavaScriptValue) -> String {
    "a JavaScript value"
  }
  #endif
}
