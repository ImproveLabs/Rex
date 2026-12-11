import ExpoModulesCore
import Foundation
import RexCore
import Synchronization

/// The same members as `Spike`, on a class that subclasses Expo's `Module` with a `definition()` as
/// existing Expo modules do: only `@ExpoModule` became `@RexModule`. Rex creates it before any app
/// context (BaseModule's `init(_detached:)` in the expo-modules-core patch) and Expo registers that one
/// instance in each app context.
@RexModule
public class SpikeLegacy: Module {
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

  @Rex var instanceId: String {
    String(UInt(bitPattern: ObjectIdentifier(self).hashValue), radix: 16)
  }

  @Rex var creations: Int {
    RexRegistry.shared.creationCount(of: SpikeLegacy.self)
  }

  @Rex var hooks: [String] {
    hookLog.withLock { $0 }
  }

  @Rex var definitionHooks: [String] {
    definitionHookLog.withLock { $0 }
  }

  @Rex func clearHooks() {
    hookLog.withLock { $0.removeAll() }
    definitionHookLog.withLock { $0.removeAll() }
  }

  @Rex func ping(label: String) {
    pinged(SpikePoint(x: 1, y: 2, label: label, tags: ["ping"]))
  }

  @Event var pinged: (SpikePoint) -> Void

  @JS func appContextId() -> String {
    guard let appContext else { return "none" }
    return String(UInt(bitPattern: ObjectIdentifier(appContext).hashValue), radix: 16)
  }

  @JS func describe(value: borrowing JavaScriptValue) -> String {
    "a JavaScript value"
  }
}
