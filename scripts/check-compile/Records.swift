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
