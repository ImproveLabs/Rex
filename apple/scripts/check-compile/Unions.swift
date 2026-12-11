// `@Union` enums that `check-compile.js` compiles in each configuration, and that `main.swift`
// decodes, encodes, and unwraps with `as(_:)` at run time.

import Core

// A `public` union mixing primitives, a `@Record`, an array, and a labeled associated value.
// `Client.swift` uses it from the `.swiftinterface`.
@Union
public enum PayloadUnion: Sendable {
  case text(String)
  case count(value: Int)
  case options(OptionalDefaultsRecord)
  case numbers([Int])
}

// A union with an optional case and a tuple payload.
@Union
public enum FlexibleUnion {
  case flag(Bool)
  case pair((x: Int, y: Int))
  case maybeText(String?)
}

// A union with backtick-escaped keyword payload labels (`default` must be unescaped in call
// position while `inout` must keep its backticks).
@Union
public enum KeywordLabelUnion {
  case integer(`default`: Int)
  case text(`inout`: String)
}

// A recursive `indirect enum` union exercising non-recursive `decodableKinds` and nested decoding.
@Union
public indirect enum JSONValue: Sendable {
  case text(String)
  case number(Double)
  case flag(Bool)
  case object([String: JSONValue])
  case array([JSONValue])
}

// A union whose cases and non-case members collide with payload type names (including inside flat
// and nested tuples) and with `_Payload0`.
@Union
public enum ShadowedTupleUnion: Sendable {
  // swift-format-ignore: AlwaysUseLowerCamelCase
  private static let PayloadUnion = 0
  // swift-format-ignore: AlwaysUseLowerCamelCase
  case _Payload0(Int)
  // swift-format-ignore: AlwaysUseLowerCamelCase
  case OptionalDefaultsRecord(OptionalDefaultsRecord)
  case segment((OptionalDefaultsRecord, OptionalDefaultsRecord))
  case nested(((OptionalDefaultsRecord, OptionalDefaultsRecord), OptionalDefaultsRecord))
  case other(PayloadUnion)
}
