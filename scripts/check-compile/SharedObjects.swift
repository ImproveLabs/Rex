// `@SharedObject` classes that `check-compile.js` compiles in each configuration, and whose places in the JavaScript
// class chain `main.swift` checks at run time. Each one conforms to `AnySharedObject` through `SharedObject`, so the
// macro must not add the conformance again.

import Combine
import Core

// The root of a chain, so its JavaScript parent is the base class. `Client.swift` subclasses it in another module.
@SharedObject
open class ChainRoot: SharedObject {}

// A class without the macro inherits the `_jsClassType` of `ChainRoot`, so core gives it the JavaScript class of
// `ChainRoot`. Swift requires a subclass of an `@unchecked Sendable` class to restate the conformance. With
// `-default-isolation MainActor`, the initializer of a plain subclass of a nonisolated class would be isolated to
// the main actor, which an override can't be, so the class is `nonisolated`.
nonisolated open class ChainMiddle: ChainRoot, @unchecked Sendable {}

// Its JavaScript parent is `ChainRoot`, the nearest class above with the macro.
@SharedObject
public final class ChainLeaf: ChainMiddle, @unchecked Sendable {}

// Its `_jsClassType` keeps the generic arguments of the class.
@SharedObject
open class GenericBox<Value>: SharedObject {}

@SharedObject
public final class IntBox: GenericBox<Int>, @unchecked Sendable {}

@SharedObject
public final class NumberRef: SharedRef<Double> {}

public enum Namespace {
  @SharedObject
  public final class Nested: SharedObject {}
}

@SharedObject
public final class ThrowingObject: SharedObject {
  @JS
  public init(value: Double, limit: Int = 10) throws {}
}

// An explicitly `@MainActor` `@SharedObject` subclass, exercising `nonisolated override` hooks,
// synchronous and asynchronous `@MainActor` functions (binding through `SharedObjectReference.call`),
// `Sendable` record arguments/results, omittable arguments, `throws`, `@Sendable` closures, `Never`,
// `nonisolated` and `@JavaScriptActor` functions on the JS thread, `@JS` properties stamped with
// `@JavaScriptActor`, and a `nonisolated` `@JS` initializer.
@MainActor
@SharedObject
public final class MainActorSharedObject: ChainRoot, @unchecked Sendable {
  @JS
  public var note: String = ""

  @JS
  public let kind: String = "main"

  @JS
  public var summary: String {
    return "\(kind):\(note)"
  }

  @JS
  public nonisolated init(note: String = "") {
    self.note = note
    super.init()
  }

  @JS
  public func focus() {}

  @JS
  public func syncLabel() -> String {
    return "sync-main"
  }

  @JS
  public func label() async -> String {
    return "main"
  }

  @JS
  public func applyOptions(_ options: OptionalDefaultsRecord) -> OptionalDefaultsRecord {
    return options
  }

  @JS
  public func select(start: Int, end: Int? = nil) -> Int {
    return end ?? start
  }

  public struct LoadError: Error {}

  @JS
  public func loadOrThrow(flag: Bool) throws -> String {
    if !flag {
      throw LoadError()
    }
    return "ok"
  }

  @JS
  public func observe(_ callback: @escaping @Sendable (String) -> Void) {
    callback("observed")
  }

  @JS
  public func abort() -> Never {
    fatalError("aborted")
  }

  @JS
  public nonisolated func ping() -> String {
    return "pong"
  }

  @JS
  public nonisolated func asyncPing() async -> String {
    return "async-pong"
  }

  @JS
  @JavaScriptActor
  public func runtimeTag(in runtime: borrowing JavaScriptRuntime) -> String {
    return kind
  }

  @JS(.concurrent)
  public func concurrentWork() async -> Int {
    return 7
  }

  @JS
  public static func sharedLabel() -> String {
    return "static-main"
  }
}

// A non-`@MainActor` `@SharedObject` with an individual `@MainActor` `@JS` function alongside
// regular JS-thread methods.
@SharedObject
public final class MixedIsolationObject: SharedObject {
  @JS
  public func runOnJS() -> String {
    return "js"
  }

  @MainActor
  @JS
  public func runOnMain(_ options: OptionalDefaultsRecord, fallback: Int = 0) throws -> OptionalDefaultsRecord {
    var copy = options
    if copy.limit == nil {
      copy.limit = fallback
    }
    return copy
  }
}

@ViewProps
public struct SampleStateProps {
  public var title = "Untitled"
}

// A `@MainActor` `@SharedObject` subclass of `ViewState<Props>` (no `@unchecked Sendable` needed on
// `ViewState`, because `@SharedObject` adds it directly on the final subclass).
@MainActor
@SharedObject
public final class SampleViewState: ViewState<SampleStateProps> {
  @Published public var isFocused = false

  @JS
  public func focus() {
    isFocused = true
  }

  @JS
  public func currentTitle() -> String {
    return props.title
  }

  @JS
  public nonisolated func stateKind() -> String {
    return "sample"
  }
}

// Static `@JS` methods named after restricted constructor properties (`name`, `length`, `arguments`,
// `caller`) redefine each property as writable before binding.
@SharedObject
public final class ConstructorPropsObject: SharedObject {
  @JS
  public static func name() -> String {
    return "ConstructorPropsObject"
  }

  @JS
  public static func length() -> Int {
    return 1
  }

  @JS
  public static func arguments() -> [String] {
    return []
  }

  @JS
  public static func caller() -> String {
    return "none"
  }
}

// Members written in JavaScript: a function with an argument label, a function under a symbol, an `async` function,
// a getter under a symbol, a property with a getter and a named setter parameter, and a static function, next to a
// native getter. The macro binds the scripts and marks the Swift members unavailable, so nothing reaches the
// `fatalError` of `#script`.
@SharedObject
public final class ScriptObject: SharedObject {
  @JS
  public var titles: [String] { ["a", "b"] }

  /// Joins the titles with the separator.
  @JS
  public func format(with separator: String) -> String {
    #script(
      """
      const titles = this.titles;
      return titles.join(separator); // A comment at the end of the script.
      """
    )
  }

  @JS(symbol: .iterator)
  public func makeIterator() -> JavaScriptObject {
    #script("return this.titles[Symbol.iterator]();")
  }

  @JS
  public func first() async throws -> String {
    #script("return this.titles[0];")
  }

  @JS(symbol: .toStringTag)
  public var tag: String {
    #script(#"return "Script" + this.constructor.name;"#)
  }

  @JS
  public var volume: Double {
    get { #script("return this._volume ?? 1;") }
    set(level) { #script("this._volume = level;") }
  }

  @JS
  public static func make() -> ScriptObject {
    #script("return new this();")
  }
}
