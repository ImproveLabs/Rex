// `@Record` structs and classes that `check-compile.js` compiles in each configuration, and that
// `main.swift` decodes, encodes, and constructs at run time.

import Core

// A `public` record with optional defaults (including one backed by a `private static let`), a
// `let` optional, longhand `Optional<T>`, and a stored property with a `didSet` observer.
// `Client.swift` constructs and decodes it from the `.swiftinterface`.
@Record
public struct OptionalDefaultsRecord: Sendable {
  private nonisolated static let defaultLimit = 5

  public var limit: Int? = defaultLimit
  public let note: String?
  public var tag: Optional<String>
  public var retries: Int = 1 {
    didSet {
      observerCount += 1
    }
  }
  private var observerCount = 0
}

// Required fields, nested records, and backticked property names (including `inout`, which Swift
// requires keeping escaped even in argument-label position).
@Record
public struct RequestRecord {
  public var path: String
  public var `default`: Bool = false
  public var `inout`: Int = 0
  public var options: OptionalDefaultsRecord = OptionalDefaultsRecord()
}

// Free-form `Any` properties. Because `Any` isn't `Sendable`, the struct needs `nonisolated` under
// `-default-isolation MainActor`.
@Record
nonisolated public struct FreeFormRecord {
  public var payload: Any = 0
  public var items: [Any] = []
  public var metadata: [String: Any]?
  public var nested: [[String: Any]]?
}

// A generic record uses string keys instead of a static `_PropNames` cache.
@Record
public struct BoxRecord<Item: JavaScriptDecodable & JavaScriptEncodable & Sendable> {
  public var value: Item
  public var label: String?
}

// A `final class` record (needs `nonisolated` under `-default-isolation MainActor`) and a tuple field.
@Record
nonisolated public final class ClassRecord {
  public var title: String
  public var range: (start: Int, end: Int) = (start: 0, end: 10)
}

// Default expressions referencing names that `decode` normally binds (`value`, `object`, `runtime`,
// `field0`), plus `private(set)` and multi-binding shared trailing type annotations.
@Record
public struct ShadowingDefaultsRecord: Sendable {
  public nonisolated static let value = 10
  public nonisolated static let object = "obj"
  public nonisolated static let runtime = "rt"
  public nonisolated static let field0 = 99

  public private(set) var a: Int = value
  public var b: String = object
  public var c: String = runtime
  public var d: Int = field0
  public var x, y: Int?
}

// Separate-extension `Record` conformance, overloaded `init(name: Int)`, and type-name shadowing in
// `_assertTypesConformance()`.
@Record
public struct SeparateExtensionRecord: Sendable {
  public typealias Defaults = OptionalDefaultsRecord

  public var name: String
  // swift-format-ignore: AlwaysUseLowerCamelCase
  public var OptionalDefaultsRecord: OptionalDefaultsRecord

  nonisolated public init(name: Int) {
    self.name = String(name)
    self.OptionalDefaultsRecord = Defaults()
  }
}

extension SeparateExtensionRecord: nonisolated Record {}

// Exercises tuple, nested-tuple, generic free-form, private-member, `_Type0`, and backticked
// `defaultJSValue` shadowing in `@Record`.
@Record
nonisolated public struct ShadowedComplexRecord {
  nonisolated public static let defaultJSValue = 7
  // swift-format-ignore: AlwaysUseLowerCamelCase
  private var _Type0 = 0
  // swift-format-ignore: AlwaysUseLowerCamelCase
  private var PayloadUnion = 0
  // swift-format-ignore: AlwaysUseLowerCamelCase
  public var OptionalDefaultsRecord: OptionalDefaultsRecord
  public var segment: (OptionalDefaultsRecord, OptionalDefaultsRecord)
  public var nested: ((OptionalDefaultsRecord, OptionalDefaultsRecord), OptionalDefaultsRecord)
  // swift-format-ignore: AlwaysUseLowerCamelCase
  public var String: String
  public var freeFormNested: [[String: Any]]
  public var extra: PayloadUnion
  public var `default`: Int = defaultJSValue
}

// Exercises ownership-specifier matching (`borrowing`) and distinct variadic overload skipping.
@Record
public struct OwnershipInitRecord {
  public var name: String

  nonisolated public init(name: borrowing String) {
    self.name = copy name
  }

  nonisolated public init(name: String...) throws {
    self.name = name.joined(separator: ",")
  }
}
