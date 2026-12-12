import ExpoModulesCore
import Foundation
import RexCore
import Synchronization

/// The same members as `Spike`, on a class that subclasses Expo's `Module` with a `definition()` as
/// existing Expo modules do, implementing the Spec generated from `rust/src/declared.rs`. Rex creates it before any app
/// context (BaseModule's `init(_detached:)` in the expo-modules-core patch) and Expo registers that one
/// instance in each app context.
@RexModule
public class SpikeLegacy: Module, SpikeLegacySpec {
  public let hookLog = Mutex<[String]>([])
  /// What the `OnStartObserving`/`OnStopObserving` definitions saw.
  public let definitionHookLog = Mutex<[String]>([])

  public func definition() -> ModuleDefinition {
    Function("legacyHello") { () -> String in
      "hello from the definition"
    }
    OnStartObserving("pinged") { [weak self] in
      self?.definitionHookLog.withLock { $0.append("start:pinged") }
    }
    OnStopObserving("pinged") { [weak self] in
      self?.definitionHookLog.withLock { $0.append("stop:pinged") }
    }
  }

  public override func didStartListening(event: String) {
    hookLog.withLock { $0.append("start:\(event)") }
  }

  public override func didStopListening(event: String) {
    hookLog.withLock { $0.append("stop:\(event)") }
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

  public var instanceId: String {
    String(UInt(bitPattern: ObjectIdentifier(self).hashValue), radix: 16)
  }

  public var creations: Int {
    RexRegistry.shared.creationCount(of: SpikeLegacy.self)
  }

  public var hooks: [String] {
    hookLog.withLock { $0 }
  }

  public var definitionHooks: [String] {
    definitionHookLog.withLock { $0 }
  }

  public func clearHooks() {
    hookLog.withLock { $0.removeAll() }
    definitionHookLog.withLock { $0.removeAll() }
  }

  public func ping(label: String) {
    pinged(SpikePoint(x: 1, y: 2, label: label, tags: ["ping"]))
  }

  @JS func appContextId() -> String {
    guard let appContext else { return "none" }
    return String(UInt(bitPattern: ObjectIdentifier(appContext).hashValue), radix: 16)
  }

  @JS func describe(value: borrowing JavaScriptValue) -> String {
    "a JavaScript value"
  }
}
