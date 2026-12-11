import ExpoModulesCore
import Foundation
import RexCore
import Synchronization

@RexRecord
nonisolated public struct SpikePoint {
  var x: Double = 0
  var y: Double = 0
  var label: String = ""
  var tags: [String] = []
}

/// A Rex module (no superclass) that the JavaScript driver (App.js) and the Rust static library
/// (rust/src/lib.rs) both call. It records which hooks the one shared listener count fired.
@RexModule
public final class Spike {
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

  @Rex func echo(_ text: String) -> String {
    text
  }

  @Rex func roundTrip(point: SpikePoint) -> SpikePoint {
    point
  }

  @Rex func noop() {}

  /// The identity of this instance, the same whichever host asks.
  @Rex var instanceId: String {
    String(UInt(bitPattern: ObjectIdentifier(self).hashValue), radix: 16)
  }

  /// How many times Rex created this module (it must stay 1).
  @Rex var creations: Int {
    RexRegistry.shared.creationCount(of: Spike.self)
  }

  @Rex var hooks: [String] {
    hookLog.withLock { $0 }
  }

  @Rex func clearHooks() {
    hookLog.withLock { $0.removeAll() }
  }

  /// Sends `pinged` to every listener, in Rust and in JavaScript.
  @Rex func ping(label: String) {
    pinged(SpikePoint(x: 1, y: 2, label: label, tags: ["ping"]))
  }

  @Event var pinged: (SpikePoint) -> Void

  // JavaScript only: these use the app context and a JavaScript value.
  @JS func appContextId() -> String {
    guard let appContext else { return "none" }
    return String(UInt(bitPattern: ObjectIdentifier(appContext).hashValue), radix: 16)
  }

  @JS func describe(value: borrowing JavaScriptValue) -> String {
    "a JavaScript value"
  }
}
