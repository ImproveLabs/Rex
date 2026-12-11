import Foundation
import RexCore
#if REX_NODE
import RexNodeAPI
#endif
import Synchronization

#if canImport(ExpoModulesCore)
import ExpoModulesCore
#endif

@RexRecord
nonisolated public struct ClipboardChange {
  var text: String = ""
  var count: Int = 0
}

@RexRecord
nonisolated public struct ClipItem {
  var text: String = ""
  var tags: [String] = []
  var pinned: Bool = false
  var score: Double? = nil
}

nonisolated public enum ClipFormat: String, Sendable, RexEnum {
  case plain
  case rich = "rich-text"
}

nonisolated public final class ClipboardEmptyException: Exception, @unchecked Sendable {
  public override var reason: String { "The clipboard is empty" }
}

/// The module that the Rust end-to-end tests call. Its state lives behind a lock, since Rust calls
/// it from any thread.
@RexModule
public final class Clipboard {
  private let state = Mutex(State())

  struct State {
    var text: String? = nil
    var items: [ClipItem] = []
    var changes = 0
    var cancellations = 0
  }

  // Hooks fire from the one listener count that Rust and JavaScript share.
  public let hookLog = Mutex<[String]>([])

  public func didStartListening(event: String) {
    hookLog.withLock { $0.append("start:\(event)") }
  }

  public func didStopListening(event: String) {
    hookLog.withLock { $0.append("stop:\(event)") }
  }

  @Rex func add(a: Int, b: Int) -> Int {
    a + b
  }

  @Rex func scale(_ value: Double, by factor: Float) -> Double {
    value * Double(factor)
  }

  @Rex func read() -> String? {
    state.withLock { $0.text }
  }

  @Rex func write(text: String) {
    let count = state.withLock { state -> Int in
      state.text = text
      state.changes += 1
      return state.changes
    }
    changed(ClipboardChange(text: text, count: count))
  }

  @Rex func echo(_ text: String) -> String {
    text
  }

  @Rex func roundTrip(item: ClipItem) -> ClipItem {
    item
  }

  @Rex func noop() {}

  @Rex func store(item: ClipItem) -> Int {
    state.withLock { state in
      state.items.append(item)
      return state.items.count
    }
  }

  @Rex func items(matching tag: String?) -> [ClipItem] {
    state.withLock { state in
      state.items.filter { tag == nil || $0.tags.contains(tag!) }
    }
  }

  @Rex func format(of text: String) -> ClipFormat {
    text.hasPrefix("<") ? .rich : .plain
  }

  @Rex func mustRead() throws -> String {
    guard let text = state.withLock({ $0.text }) else {
      throw ClipboardEmptyException()
    }
    return text
  }

  @Rex func pick(delayMs: Int) async throws -> String {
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

  @Rex func clear() async {
    state.withLock { $0.text = nil }
  }

  @Rex var ready: Bool { true }

  @Rex var changeCount: Int { state.withLock { $0.changes } }

  /// How many `pick` calls were cancelled while they waited.
  @Rex var cancellations: Int { state.withLock { $0.cancellations } }

  /// The hooks in the order the shared listener count called them.
  @Rex var hooks: [String] { hookLog.withLock { $0 } }

  /// For the tests of the listener count in a build without JavaScript: reports a JavaScript
  /// listener as the Expo adapter does.
  @Rex func simulateJavaScriptListener(event: String, listening: Bool) {
    _rexEvents.javaScriptListening(event: event, listening)
  }

  /// Sends `cleared` (an event without a payload).
  @Rex func clearAndNotify() {
    state.withLock { $0.text = nil }
    onCleared()
  }

  @Event var changed: (ClipboardChange) -> Void

  @Event var onCleared: () -> Void

  #if canImport(ExpoModulesCore)
  // JavaScript only: it takes a JavaScript value, which has no meaning in Rust.
  @JS func describe(value: borrowing JavaScriptValue) -> String {
    "a JavaScript value"
  }
  #endif
}
