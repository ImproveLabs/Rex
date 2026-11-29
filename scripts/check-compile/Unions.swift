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
