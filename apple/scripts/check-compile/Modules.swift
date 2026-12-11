// `@ExpoModule`, `@Event`, and `@JS` fixtures that `check-compile.js` compiles in each
// configuration, and whose metadata, decoration, and events `main.swift` checks at run time.

import Core

// A `~Copyable` payload for `@Event(.inline)` compile checks. It's `nonisolated`, so its conformance to
// `JavaScriptEncodable` isn't isolated to the main actor with `-default-isolation MainActor`: the event dispatcher
// encodes the payload on the JavaScript thread.
nonisolated public struct NonCopyablePayload: ~Copyable, Sendable, JavaScriptEncodable {
  public init() {}

  @JavaScriptActor
  public static func encode(
    _ value: borrowing Self,
    in runtime: borrowing JavaScriptRuntime
  ) throws -> JavaScriptValue {
    return try String.encode("noncopyable", in: runtime)
  }

  @JavaScriptActor
  public static func encode(
    _ value: borrowing Self,
    into slot: borrowing JavaScriptValue.Slot,
    in runtime: borrowing JavaScriptRuntime
  ) throws {
    try String.encode("noncopyable", into: slot, in: runtime)
  }
}

// A standalone `@ExpoModule` (no `Module` superclass) registering classes (including a generic
// specialization) and views, with `@JS` functions, properties, options, closures, tuples, runtime
// parameters, and symbol keys.
@ExpoModule(
  "KitchenSink",
  classes: [ChainRoot.self, Counter.self, GenericBox<Int>.self],
  views: [CardView.self, SliderView.self]
)
public final class KitchenSinkModule {
  public typealias Span = (start: Int, end: Int)

  @JS
  public var count: Int = 0

  @JS
  public lazy var lazyLabel: String = "lazy"

  @JS(.cached)
  public var cachedVersion: String {
    return "1.0"
  }

  @JS
  public func reset() {}

  @JS
  public func syncAdd(_ a: Int, _ b: Int = 1, tag: String?) throws -> Int {
    return a + b
  }

  @JS(.withAsync("computeAsync"))
  public func compute(_ x: Int) -> Int {
    return x * 2
  }

  @JS(.concurrent)
  public func loadConcurrent(_ id: String) async throws -> OptionalDefaultsRecord {
    return OptionalDefaultsRecord()
  }

  @JS
  public func withRuntime(_ label: String, in runtime: borrowing JavaScriptRuntime) -> String {
    return label
  }

  @JS
  public func withClosures(
    _ onDone: () -> Void,
    _ onValue: @Sendable (Int) throws -> String,
    _ onOptional: sending ((Int) -> Void)?,
    _ onAsync: (String) async throws -> Int
  ) {}

  @JS
  public func asyncWithClosure(_ onTick: (Int) -> Void) async {
    onTick(1)
  }

  @JS(.withAsync("runWithClosureAsync"))
  public func runWithClosure(_ onTick: (Int) -> Void) {
    onTick(1)
  }

  @JS
  public func nonThrowingTyped(_ value: (_: Int), _ extra: (_: OptionalDefaultsRecord)?) throws(Never) -> (_: Int) {
    return value
  }

  @JS
  public func rethrowingHelper(_ body: (() throws -> Int)? = nil) rethrows -> Int {
    return try body?() ?? 0
  }

  @JS(.withAsync("abortAsync"))
  public func abortSync() -> Never {
    fatalError("unreachable")
  }

  @JS
  public func abortOnlyAsync() async -> Never {
    fatalError("unreachable")
  }

  @JS
  public func `default`(`in` value: Int) -> Int {
    return value
  }

  @JS
  public func shift(_ span: Span, by delta: Int) -> Span {
    return (start: span.start + delta, end: span.end + delta)
  }

  @JS(symbol: .iterator)
  public func iterate() -> [Int] {
    return [1, 2, 3]
  }

  @JS(symbol: .asyncIterator)
  public func iterateAsync() async -> [Int] {
    return [1, 2, 3]
  }

  @JS(symbol: "app.token")
  public var appToken: String {
    return "tok"
  }

  @JS(symbol: .toStringTag, .cached)
  public var tag: String {
    return "KitchenSink"
  }
}

// An `@ExpoModule` inheriting from `Module` (`AnyModule & BaseModule`) with a `definition()`
// method (stamped with `@ModuleDefinitionBuilder` by the macro) and `@Event` dispatch modes.
@ExpoModule
public final class SubclassModule: Module, @unchecked Sendable {
  public func definition() -> ModuleDefinition {}

  @Event
  public var onPing: () -> Void

  @Event
  public var onProgress: (Int) -> Void

  @Event
  public var onOptions: (OptionalDefaultsRecord) -> Void

  @Event("customEvent", .inline)
  public var onCustom: (PayloadUnion) -> Void

  @Event(.blocking)
  public var onRange: ((start: Int, end: Int)) -> Void

  @Event(.inline)
  public var onNonCopyable: (consuming NonCopyablePayload) -> Void

  // Free-form payloads, which aren't `Sendable`, so the Swift 6 language mode needs them `sending`.
  @Event
  public var onInfo: (sending [String: Any]) -> Void

  @Event(.blocking)
  public var onItems: (sending [Any]?) -> Void

  @JS
  public func echo(_ value: PayloadUnion) -> PayloadUnion {
    return value
  }
}

// An explicitly `@MainActor`-isolated standalone `@ExpoModule`, exercising `nonisolated AnyModule`
// conformance and `nonisolated` synthesized witnesses under every compiler version.
@MainActor
@ExpoModule("MainActorOnly", classes: [Counter.self], views: [CardView.self])
public final class MainActorModule {
  @JS
  public func label() async -> String {
    return "main"
  }
}

// A `@SharedObject` with `@Event` and `@JS` members (including a symbol key).
@SharedObject
public final class EmitterObject: SharedObject, @unchecked Sendable {
  @Event
  public var onChange: (Int) -> Void

  @Event(.inline)
  public var onDone: () -> Void

  @JS(symbol: .toStringTag)
  public func tagName() -> String {
    return "EmitterObject"
  }
}

// A module with members written in JavaScript.
@ExpoModule
public final class ScriptModule {
  @JS
  public func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
    #script("return Math.min(Math.max(value, low), high);")
  }

  @JS(symbol: "app.describe")
  public var label: String {
    #script("return 'ScriptModule';")
  }
}
