// The Expo half of RexCore, compiled only where expo-modules-core is present. It lets Expo's
// runtime bind the instance that Rex owns, and keeps Rust in charge of the module's state.

#if canImport(ExpoModulesCore)
import ExpoModulesCore
import RexCoreC
import Foundation

/// With Expo, an event payload must also be encodable to JavaScript.
public typealias _RexJavaScriptPayload = JavaScriptEncodable

/// Lets the Expo adapter hand the module the app context of the runtime that binds it. `@RexModule`
/// implements it with the `appContext` that `@ExpoModule`'s expansion declares.
public protocol RexExpoAttachable: AnyModule {
  func _rexAttach(appContext: AppContext?)
}

/// The module that Expo registers for a `@RexModule` class: an adapter over the instance that the
/// Rex registry owns. Expo creates one adapter per app context (so a JavaScript reload creates a new
/// adapter); the module instance stays the same, and Rust keeps calling it throughout.
///
/// - The JavaScript object is decorated by the module's own `_decorateModule` (Expo's expansion), so
///   JavaScript calls the shared instance exactly as it calls an `@ExpoModule`.
/// - Expo's listener hooks are reported into the module's `RexEventDispatcher`, which keeps the one
///   count across both hosts and calls the module's hooks; Expo never calls them directly.
/// - `@Event` sends through the dispatcher, which forwards to this adapter's `_eventDispatcher` (the one
///   that Expo links to the JavaScript object) while the adapter is bound.
public final class RexExpoModule<M: RexModule & RexExpoAttachable>: BaseModule, AnyModule, @unchecked Sendable {
  public let module: M
  private let lock = NSLock()
  private var javaScriptEvents: [String: Int] = [:]

  public required init(appContext: AppContext) {
    module = RexRegistry.shared.instance(of: M.self)
    super.init(appContext: appContext)
    module._rexAttach(appContext: appContext)
    module._rexEvents.bindJavaScript(self._eventDispatcher)
  }

  deinit {
    module._rexEvents.unbindJavaScript(self._eventDispatcher)
    // The runtime is gone: its listeners leave without `removeListener`.
    for (event, count) in javaScriptEvents where count > 0 {
      module._rexEvents.javaScriptListening(event: event, false)
    }
  }

  public static var _jsName: String { M._jsName }
  public static var _classTypes: [any AnyJavaScriptClass.Type] { M._classTypes }
  public static var _viewTypes: [any AnyNativeView.Type] { M._viewTypes }

  public func definition() -> ModuleDefinition {
    module.definition()
  }

  @JavaScriptActor
  public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
    try module._decorateModule(object: object, in: runtime)
  }

  public override func didStartListening(event: String) {
    lock.withLock { javaScriptEvents[event, default: 0] += 1 }
    module._rexEvents.javaScriptListening(event: event, true)
  }

  public override func didStopListening(event: String) {
    lock.withLock { javaScriptEvents[event, default: 0] -= 1 }
    module._rexEvents.javaScriptListening(event: event, false)
  }
}

// MARK: - Subclasses of Module

/// A `@RexModule` subclass of Expo's `Module` is registered as itself, not through `RexExpoModule`: Expo's registry
/// asks it for its one instance (`_SharedInstanceModule`, from Rex's patch of expo-modules-core) and attaches the app
/// context to it. So JavaScript, Expo's registry and Rust all see the one object, with its own `definition()`, lifecycle
/// hooks, `appContext` and `_eventDispatcher`.
extension RexModule where Self: BaseModule & AnyModule {
  public static func _sharedInstance(attachingTo appContext: AppContext) -> AnyModule {
    let module = RexRegistry.shared.instance(of: Self.self)
    module._attach(appContext: appContext)
    return module
  }

  /// Connects the module's Expo event dispatcher to Rex: each event also goes to the Rust listeners (`forward`, which
  /// the macro writes from the module's `@Event` properties), and the listening hooks run when the listeners of both
  /// hosts together start or stop.
  public func _rexConnectExpoEvents(_ forward: @escaping @Sendable (Self, String, UnsafeRawPointer) -> Void) {
    let events = _rexEvents
    let dispatcher = _eventDispatcher
    dispatcher._forward = { [unowned self] event, payload in
      forward(self, event, payload)
    }
    // A change of JavaScript's listeners: Expo runs the hooks when the total started or stopped.
    dispatcher._listening = { event, isListening in
      events.javaScriptListening(event: event, isListening, runsHooks: false)
    }
    // A change of Rust's listeners: run Expo's hooks as JavaScript's listeners would, or only the module's own
    // when no app context has bound it.
    events.hookRunner = { [unowned self] event, isListening in
      if !dispatcher._runListeningHooks(event: event, isListening: isListening) {
        if isListening {
          self.didStartListening(event: event)
        } else {
          self.didStopListening(event: event)
        }
      }
    }
  }
}

/// Sends the payload of an event of a `Module` subclass to the Rust listeners.
public func _rexForwardEvent<P: RexEncodable>(_ events: RexEventDispatcher, _ event: String, _ payload: UnsafeRawPointer, as type: P.Type) {
  events.deliverToRust(event) { payload.assumingMemoryBound(to: P.self).pointee.rexEncode(into: &$0) }
}

/// A payload without a Rust encoding goes to JavaScript only.
public func _rexForwardEvent<P: ~Copyable>(_ events: RexEventDispatcher, _ event: String, _ payload: UnsafeRawPointer, as type: P.Type) {}

/// An event without a payload.
public func _rexForwardEvent(_ events: RexEventDispatcher, _ event: String) {
  events.deliverToRust(event) { _ in }
}

extension RexEventDispatcher {
  func bindJavaScript(_ dispatcher: EventDispatcher) {
    javaScriptSinkLock.withLock { javaScriptSink = dispatcher }
  }

  func unbindJavaScript(_ dispatcher: EventDispatcher) {
    javaScriptSinkLock.withLock {
      if javaScriptSink === dispatcher {
        javaScriptSink = nil
      }
    }
  }

  private var javaScriptDispatcher: EventDispatcher? {
    javaScriptSinkLock.withLock { javaScriptSink as? EventDispatcher }
  }

  func _dispatchToJavaScript(_ event: String) {
    javaScriptDispatcher?._dispatch(event)
  }

  func _dispatchToJavaScript<Payload: JavaScriptEncodable>(_ event: String, _ payload: sending Payload) {
    javaScriptDispatcher?._dispatch(event, payload)
  }

  // Payloads that only JavaScript can receive (a tuple or a free-form value, which `@Event` encodes
  // with a closure, or a type without a Rust encoding) go to JavaScript only.

  public func _dispatch<Payload: JavaScriptEncodable>(_ event: String, _ payload: sending Payload) {
    _dispatchToJavaScript(event, payload)
  }

  public func _dispatch<Payload>(
    _ event: String,
    _ payload: sending Payload,
    encode: @escaping @Sendable @JavaScriptActor (Payload, borrowing JavaScriptValue.Slot, borrowing JavaScriptRuntime) throws -> Void
  ) {
    javaScriptDispatcher?._dispatch(event, payload, encode: encode)
  }
}

// MARK: - RexBuffer in JavaScript

/// The buffers JavaScript holds, by base address.
final class RexGivenBuffers: @unchecked Sendable {
  private let lock = NSLock()
  private var given: [UnsafeMutableRawPointer: (block: OpaquePointer, count: Int)] = [:]

  func withLock<R>(_ body: (inout [UnsafeMutableRawPointer: (block: OpaquePointer, count: Int)]) -> R) -> R {
    lock.lock()
    defer { lock.unlock() }
    return body(&given)
  }
}

/// JavaScript sees a `RexBuffer` as an `ArrayBuffer` over the same memory (Expo's zero-copy `wrap`), which holds
/// one reference to the block while JavaScript holds the `ArrayBuffer`. JavaScript can hand it back: the
/// decoder finds the block by the `ArrayBuffer`'s base address among the buffers Rex gave JavaScript, so
/// an `ArrayBuffer` that Rex did not make is refused (`ERR_REX_BUFFER_NOT_REX`), never read as a block.
/// Android gives JavaScript an opaque `SharedObject` instead, since its buffer is a Kotlin `ByteBuffer`.
extension RexBuffer: JavaScriptEncodable, JavaScriptDecodable {
  private static let given = RexGivenBuffers()

  public static var decodableKinds: JavaScriptValueKinds { .object }

  
  public static func encode(_ value: borrowing RexBuffer, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
    let block = value.block
    let base = value.baseAddress
    let count = value.count
    rex_buffer_retain(block)
    given.withLock { $0[base] = (block, count) }
    let arrayBuffer = try ArrayBuffer.wrap(dataWithoutCopy: UnsafeMutableRawBufferPointer(start: base, count: count)) {
      given.withLock { _ = $0.removeValue(forKey: base) }
      rex_buffer_release(block)
    }
    return try ArrayBuffer.encode(arrayBuffer, in: runtime)
  }

  
  public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> RexBuffer {
    let arrayBuffer = try ArrayBuffer.decode(value, in: runtime)
    let found = arrayBuffer.withUnsafeMutableBytes { bytes in
      given.withLock { given -> OpaquePointer? in
        guard let base = bytes.baseAddress, let entry = given[base], entry.count == bytes.count else { return nil }
        rex_buffer_retain(entry.block)
        return entry.block
      }
    }
    guard let found else {
      throw RexDecodeError.coded(code: "ERR_REX_BUFFER_NOT_REX", message: "This ArrayBuffer is not a RexBuffer: pass one that a Rex member returned")
    }
    let buffer = RexBuffer(adopting: found)
    if buffer.isClosed {
      throw RexDecodeError.coded(code: "ERR_REX_BUFFER_CLOSED", message: "The RexBuffer was closed")
    }
    return buffer
  }
}
#endif
