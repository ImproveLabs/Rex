// `@SharedObject` classes that `check-compile.js` compiles in each configuration, and whose places in the JavaScript
// class chain `main.swift` checks at run time. Each one conforms to `AnySharedObject` through `SharedObject`, so the
// macro must not add the conformance again.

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

// An explicitly `@MainActor` `@SharedObject` subclass, exercising `nonisolated override` hooks.
@MainActor
@SharedObject
public final class MainActorSharedObject: ChainRoot, @unchecked Sendable {
  @JS
  public func label() async -> String {
    return "main"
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
