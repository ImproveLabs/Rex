import SwiftParser
import SwiftSyntax

/// The JavaScript property key that a `@JS` function or property binds under: a string name, from
/// `@JS("name")` or the Swift name, or a symbol, from `@JS(symbol: ...)`.
///
/// - `@JS(symbol: .iterator)` binds under a well-known symbol, `Symbol.iterator`. The case name is
///   a case of `JavaScriptSymbol.WellKnown`, which the macro declaration type-checks.
/// - `@JS(symbol: "app.id")` binds under the symbol that the global registry holds for the key,
///   `Symbol.for("app.id")`.
internal enum JSMemberKey: Hashable {
  /// The name in the form of `literalContent(of:)`, which the generated code puts between quotes.
  case name(String)
  /// The name of a case of `JavaScriptSymbol.WellKnown`, such as `iterator`.
  case wellKnownSymbol(String)
  /// The registry key, the value of the string literal with its escape sequences decoded.
  case registeredSymbol(String)

  /// The key of a `@JS` member: the `symbol:` argument of the attribute when it has one, else the
  /// string name of the attribute, else `defaultName` (escaped for string-literal interpolation).
  init(attribute: AttributeSyntax, defaultName: String) {
    self = symbolKey(of: attribute) ?? .name(jsNameArgument(of: attribute) ?? swiftStringLiteralContent(defaultName))
  }

  var isSymbol: Bool {
    if case .name = self {
      return false
    }
    return true
  }

  /// True for a well-known symbol that an object up the prototype chain of a binding target holds in a
  /// way that an assignment can't shadow:
  /// - `Symbol.hasInstance`, a read-only property of `Function.prototype`, which a shared object
  ///   constructor inherits;
  /// - `Symbol.toStringTag`, an accessor without a setter on the prototype of the base `SharedObject`
  ///   class, which core defines.
  ///
  /// A function under such a key is defined with `defineProperty` before it is bound.
  var isInheritedReadOnly: Bool {
    guard case .wellKnownSymbol(let name) = self else {
      return false
    }
    return name == "hasInstance" || name == "toStringTag"
  }

  /// True for a property name that a JavaScript constructor function cannot overwrite via `[[Set]]`
  /// (`setProperty`):
  /// - `name` and `length`, non-writable, configurable own data properties on every function;
  /// - `arguments` and `caller`, restricted accessor properties on `Function.prototype` whose setter
  ///   always throws a `TypeError`.
  ///
  /// A static `@JS` function under such a name is redefined as a writable own data property with
  /// `defineProperty` before it is bound.
  var isConstructorReadOnly: Bool {
    guard case .name(let name) = self else {
      return false
    }
    return name == "name" || name == "length" || name == "arguments" || name == "caller"
  }

  /// How diagnostics name the key, as JavaScript code would write it: `name`, `Symbol.iterator` or
  /// `Symbol.for("app.id")`.
  var description: String {
    switch self {
    case .name(let name):
      return name
    case .wellKnownSymbol(let name):
      return "Symbol.\(name)"
    case .registeredSymbol(let key):
      return "Symbol.for(\(swiftStringLiteral(key)))"
    }
  }

  /// The string literal of the `name` of a function bound under the key, as JavaScript gives it to a
  /// method: the string name, or the description of the symbol in brackets, such as
  /// `[Symbol.iterator]` or `[app.id]`. It names the function in an argument count error.
  var functionNameLiteral: String {
    switch self {
    case .name(let name):
      return "\"\(name)\""
    case .wellKnownSymbol(let name):
      return "\"[Symbol.\(name)]\""
    case .registeredSymbol(let key):
      return swiftStringLiteral("[\(key)]")
    }
  }

  /// The `name` that JavaScript gives a function under the key, as a plain string: the name, or the
  /// description of the symbol in brackets, such as `[Symbol.iterator]` or `[app.id]`, as in
  /// `functionNameLiteral`. JavaScript names a getter and a setter with `get ` or `set ` before it.
  var functionName: String {
    switch self {
    case .name(let name):
      return stringValue(ofLiteralContent: name)
    case .wellKnownSymbol(let name):
      return "[Symbol.\(name)]"
    case .registeredSymbol(let key):
      return "[\(key)]"
    }
  }

  /// The expression that the generated code passes as the key: a string literal, or a throwing call
  /// that gets the symbol from the runtime in scope (see `tryPrefix`). A well-known symbol is cached
  /// in the runtime after its first use.
  var expression: String {
    switch self {
    case .name(let name):
      return "\"\(name)\""
    case .wellKnownSymbol(let name):
      return "JavaScriptSymbol.wellKnown(runtime, .\(name))"
    case .registeredSymbol(let key):
      return "JavaScriptSymbol.for(runtime, \(swiftStringLiteral(key)))"
    }
  }

  /// The key argument of `JavaScriptObject.setProperty(_:value:)`, which sets a value that the generated
  /// code already has, such as a function written in JavaScript: the string literal, or a
  /// `JavaScriptPropNameID` of the symbol, which the generated code gets from the runtime (see
  /// `tryPrefix`).
  var valueKeyExpression: String {
    return isSymbol ? "JavaScriptPropNameID(runtime, symbol: \(expression))" : expression
  }

  /// How the label of an evaluated script names the key after the name of its object, as the content of
  /// a Swift string literal: `.name`, or the symbol in brackets, as in `functionNameLiteral`, such as
  /// `[Symbol.iterator]` or `[app.id]`.
  var scriptLabelSuffix: String {
    switch self {
    case .name(let name):
      return ".\(name)"
    case .wellKnownSymbol(let name):
      return "[Symbol.\(name)]"
    case .registeredSymbol(let key):
      return swiftStringLiteralContent("[\(key)]")
    }
  }

  /// The key argument of `JavaScriptObject.defineLazyProperty`: the string literal, or a
  /// `JavaScriptSymbol.Shared` under the `symbol:` label, `.wellKnown(.<case>)` or `.for(<registry key>)`.
  /// The function gets the symbol from the runtime, so a statement passing a symbol needs `tryPrefix` too.
  var lazyPropertyArgument: String {
    switch self {
    case .name(let name):
      return "\"\(name)\""
    case .wellKnownSymbol(let name):
      return "symbol: .wellKnown(.\(name))"
    case .registeredSymbol(let key):
      return "symbol: .for(\(swiftStringLiteral(key)))"
    }
  }

  /// The `try ` that a statement passing `expression` needs, or an empty string for a string key.
  var tryPrefix: String {
    return isSymbol ? "try " : ""
  }
}

/// The spellings of the type of the well-known symbols that a `symbol:` argument can name before the
/// case. Any other base, such as a constant `Keys.iterator` of type `String`, isn't a well-known
/// symbol.
private let wellKnownSymbolTypeNames: Set<String> = [
  "JavaScriptSymbol.WellKnown",
  "ExpoModulesJSI.JavaScriptSymbol.WellKnown",
  "ExpoModulesCore.JavaScriptSymbol.WellKnown",
]

/// The key of a `symbol:` argument, or `nil` when the attribute has none or the argument is neither
/// a case of `JavaScriptSymbol.WellKnown` (`.iterator`, `JavaScriptSymbol.WellKnown.iterator`) nor a
/// string literal without interpolation, which `@JS` reports.
internal func symbolKey(of attribute: AttributeSyntax) -> JSMemberKey? {
  guard let argument = symbolArgument(of: attribute) else {
    return nil
  }
  if let member = argument.expression.as(MemberAccessExprSyntax.self) {
    if let base = member.base, !wellKnownSymbolTypeNames.contains(base.trimmedDescription) {
      return nil
    }
    return .wellKnownSymbol(withoutBackticks(member.declName.baseName.text))
  }
  if let value = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
    return .registeredSymbol(value)
  }
  return nil
}

/// The `symbol:` argument of an attribute, or `nil` when it has none.
internal func symbolArgument(of attribute: AttributeSyntax) -> LabeledExprSyntax? {
  return attribute.arguments?.as(LabeledExprListSyntax.self)?.first { $0.label?.text == "symbol" }
}
