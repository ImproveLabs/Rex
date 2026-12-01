// Uses of `#script` that the macros must report, and Swift uses of members written in JavaScript. `check-compile.js`
// type-checks this file on its own and expects an error on each line after an `expect-error` comment, and on no other
// line. `#script` reports a use outside a binding class from the lexical context that the compiler passes, and a Swift
// use fails on the attribute that the class macro adds, so only the compiler can show these errors.

import Core

@SharedObject
public final class ScriptErrors: SharedObject {
  @JS
  public func format() -> String {
    #script("return 'x';")
  }

  @JS
  public var count: Int {
    #script("return 1;")
  }

  // expect-error
  public func withoutJS() -> String { #script("return 'x';") }

  @JS
  public func notOnlyStatement() -> String {
    _ = 1
    // expect-error
    #script("return 'x';")
  }

  // expect-error
  @JS public let stored: String = #script("return 'x';")

  @JS
  public var mixed: Int {
    get { #script("return 1;") }
    // expect-error
    set {}
  }

  // expect-error
  @JS public subscript(index: Int) -> Int {
    // expect-error
    #script("return 0;")
  }

  deinit {
    // expect-error
    #script("return;")
  }

  @JS
  // expect-error
  public func padded(text: String, by count: Int = 2) -> String {
    #script("return text;")
  }

  @JS
  // expect-error
  public func scriptInDefault(text: String = #script("return '';")) -> String {
    #script("return text;")
  }

  @JS
  // expect-error
  public func label(`my value`: Int) -> String {
    #script("return '';")
  }

  public func useFromSwift() {
    // expect-error
    _ = format()
    // expect-error
    _ = count
  }
}

public struct Plain {
  // expect-error
  @JS public func outside() -> String { #script("return 'x';") }
}

// expect-error
public func topLevel() -> String { #script("return 'x';") }
