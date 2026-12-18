import ExpoModulesCore
import Foundation
import RexcCore
import Synchronization

/// A Rexc module (no superclass) that the JavaScript driver (App.js) and the Rust static library
/// (rust/src/spike_calls.rs) both call. It records which hooks the one shared listener count fired.
@RexcModule
public final class Spike: SpikeSpec {
  public let hookLog = Mutex<[String]>([])

  public func pingedObserved() {
    hookLog.withLock { $0.append("start:pinged") }
  }

  public func pingedUnobserved() {
    hookLog.withLock { $0.append("stop:pinged") }
  }

  public func add(a: Int, b: Int) -> Int {
    a + b
  }

  public func echo(text: String) -> String {
    text
  }

  public func roundTrip(point: SpikePoint) -> SpikePoint {
    point
  }

  public func noop() {}

  /// The identity of this instance, the same whichever host asks.
  public var instanceId: String {
    String(UInt(bitPattern: ObjectIdentifier(self).hashValue), radix: 16)
  }

  /// How many times Rexc created this module (it must stay 1).
  public var creations: Int {
    RexcRegistry.shared.creationCount(of: Spike.self)
  }

  public var hooks: [String] {
    hookLog.withLock { $0 }
  }

  public func clearHooks() {
    hookLog.withLock { $0.removeAll() }
  }

  /// Sends `pinged` to every listener, in Rust and in JavaScript.
  public func ping(label: String) {
    pinged(SpikePoint(x: 1, y: 2, label: label, tags: ["ping"]))
  }

  // JavaScript only: these use the app context and a JavaScript value.
  @JS func appContextId() -> String {
    guard let appContext else { return "none" }
    return String(UInt(bitPattern: ObjectIdentifier(appContext).hashValue), radix: 16)
  }

  @JS func describe(value: borrowing JavaScriptValue) -> String {
    "a JavaScript value"
  }
}
