import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

// A `@JS` member written in JavaScript is a function whose body is only `#script("...")`, or a computed
// property whose getter, and setter when it has one, are only `#script("...")`. The string is the body
// of a JavaScript function with the parameters of the Swift member. `#script` expands to
// `fatalError(...)`, so the Swift body type-checks for any type (see `ScriptMacro`). The class macro
// evaluates each function in its decorate hook and binds it instead of a native one, and its member
// attribute role marks the member unavailable in Swift.
//
// `ScriptMacro` reports a use outside a binding class when its lexical context shows one. The lexical
// context leaves out bodies, accessors and initial values, and differs between compilers, so the class
// macro reports the misuses in its body (see `diagnoseScriptMembers`).

/// The name of the macro, as `#script` is written.
internal let scriptMacroName = "script"

/// The use of `#script` that `item` is, or `nil` for any other statement. A freestanding macro in a
/// statement position can be parsed as a declaration or as an expression.
private func scriptCall(in item: CodeBlockItemSyntax) -> (any FreestandingMacroExpansionSyntax)? {
  var node = Syntax(item.item)
  if let statement = node.as(ExpressionStmtSyntax.self) {
    node = Syntax(statement.expression)
  }
  guard let call = node.asProtocol(FreestandingMacroExpansionSyntax.self),
    call.macroName.text == scriptMacroName
  else {
    return nil
  }
  return call
}

/// The `#script(...)` that is the only statement of `statements`, or `nil`.
internal func soleScriptCall(in statements: CodeBlockItemListSyntax?) -> (any FreestandingMacroExpansionSyntax)? {
  guard let statements, statements.count == 1, let item = statements.first else {
    return nil
  }
  return scriptCall(in: item)
}

/// The JavaScript body of a `#script(...)`: the value of its string literal, or `nil` when the argument
/// isn't one string literal without interpolation, which `ScriptMacro` reports.
internal func scriptSource(of call: some FreestandingMacroExpansionSyntax) -> String? {
  guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
    call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
    let literal = argument.expression.as(StringLiteralExprSyntax.self)
  else {
    return nil
  }
  return literal.representedLiteralValue
}

/// The source that the decorate hook evaluates for a `#script(...)`: a function with the given name and
/// parameters and the body of the script, as the content of a plain Swift string literal, or `nil` when
/// the argument isn't a string literal (see `scriptSource(of:)`). For example, for `format`:
///
///   ({ "format": function (separator) { return this.titles.join(separator);
///   } })["format"]
///
/// - The function is the value of a property with the name as the key, so JavaScript names it, as it
///   names a function in an object literal. A named function expression (`function format() {}`) would
///   also bind the name in the body, where it would hide a global with the same name, and it can't take a
///   name that isn't an identifier, such as `[Symbol.iterator]` or `get tag`.
/// - It's always a `function` (an `async function` for an `async` member), so JavaScript passes the
///   object that it calls the member on as `this`, which an arrow function wouldn't get.
/// - The object literal is in parentheses, so that `eval` reads an expression and not a block.
/// - The body starts on the first line, so that the lines of a syntax error or a stack trace are the
///   lines of the script. The closing brace goes on a new line, so that a line comment at the end of the
///   body doesn't hide it.
internal func evaluatedScriptLiteralContent(
  of call: some FreestandingMacroExpansionSyntax,
  name: String,
  parameters: [String],
  isAsync: Bool = false
) -> String? {
  guard let body = scriptSource(of: call) else {
    return nil
  }
  let key = javaScriptStringLiteral(name)
  let function = "\(isAsync ? "async function" : "function") (\(parameters.joined(separator: ", ")))"
  return swiftStringLiteralContent("({ \(key): \(function) { \(body)\n} })[\(key)]")
}

/// A JavaScript string literal whose value is `value`, in double quotes. A quote, a backslash, the line
/// terminators and the other control characters are escaped, so any value gives a valid literal.
internal func javaScriptStringLiteral(_ value: String) -> String {
  var literal = "\""
  for scalar in value.unicodeScalars {
    switch scalar {
    case "\"":
      literal += "\\\""
    case "\\":
      literal += "\\\\"
    case "\n":
      literal += "\\n"
    case "\r":
      literal += "\\r"
    case "\u{2028}", "\u{2029}":
      literal += javaScriptUnicodeEscape(scalar)
    case _ where scalar.value < 0x20 || scalar.value == 0x7F:
      literal += javaScriptUnicodeEscape(scalar)
    default:
      literal.unicodeScalars.append(scalar)
    }
  }
  return literal + "\""
}

/// The `\uXXXX` escape of a scalar in the Basic Multilingual Plane, for a JavaScript string literal.
private func javaScriptUnicodeEscape(_ scalar: Unicode.Scalar) -> String {
  let hex = String(scalar.value, radix: 16)
  return "\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
}

/// The `#script(...)` of a function written in JavaScript, or `nil` when the body isn't only `#script`.
internal func functionScriptCall(_ funcDecl: FunctionDeclSyntax) -> (any FreestandingMacroExpansionSyntax)? {
  return soleScriptCall(in: funcDecl.body?.statements)
}

/// The source that the decorate hook evaluates for a function written in JavaScript, with the `name` that
/// JavaScript gives the function under its key (see `evaluatedScriptLiteralContent(of:name:parameters:isAsync:)`
/// and `JSMemberKey.functionName`), or `nil` when the function isn't one or its script isn't a string
/// literal.
internal func evaluatedFunctionScript(of funcDecl: FunctionDeclSyntax, name: String) -> String? {
  return functionScriptCall(funcDecl).flatMap {
    evaluatedScriptLiteralContent(
      of: $0,
      name: name,
      parameters: scriptParameterNames(of: funcDecl),
      isAsync: funcDecl.signature.effectSpecifiers?.asyncSpecifier != nil
    )
  }
}

/// The JavaScript parameters of a function written in JavaScript: the internal name of each Swift
/// parameter, which `scan-exports` also reports to TypeScript. The runtime parameter, which `@JS`
/// reports, takes no argument from JavaScript, so it's left out.
internal func scriptParameterNames(of funcDecl: FunctionDeclSyntax) -> [String] {
  return funcDecl.signature.parameterClause.parameters.filter { !isRuntimeParameter($0) }.map {
    scriptParameterName(of: $0)
  }
}

/// The JavaScript name of a parameter of a function written in JavaScript: its internal name, or `_`
/// when it has none, which `@JS` reports.
internal func scriptParameterName(of parameter: FunctionParameterSyntax) -> String {
  return withoutBackticks((parameter.secondName ?? parameter.firstName).text)
}

/// The JavaScript parameter of a setter written in JavaScript: the name in `set(name)`, or `newValue`, as
/// in Swift.
internal func scriptParameterName(of setter: AccessorDeclSyntax) -> String {
  return setter.parameters.map { withoutBackticks($0.name.text) } ?? "newValue"
}

/// True when `name` is a JavaScript identifier, which can name a parameter: it starts with `$`, `_` or a
/// character with the Unicode property `ID_Start`, and continues with `$`, a zero-width joiner or
/// non-joiner, or characters with `ID_Continue`. Swift allows other names, such as a raw identifier
/// (`` `my value` ``) or an emoji.
internal func isJavaScriptIdentifier(_ name: String) -> Bool {
  guard let first = name.unicodeScalars.first, first == "$" || first == "_" || first.properties.isIDStart else {
    return false
  }
  return name.unicodeScalars.dropFirst().allSatisfy { scalar in
    scalar == "$" || scalar == "\u{200C}" || scalar == "\u{200D}" || scalar.properties.isIDContinue
  }
}

/// The words that JavaScript reserves, which can't name a parameter of a function written in JavaScript.
/// Swift allows some of them as names, such as `delete` or `typeof`.
internal let javaScriptReservedWords: Set<String> = [
  "arguments", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default",
  "delete", "do", "else", "enum", "eval", "export", "extends", "false", "finally", "for", "function", "if",
  "implements", "import", "in", "instanceof", "interface", "let", "new", "null", "package", "private",
  "protected", "public", "return", "static", "super", "switch", "this", "throw", "true", "try", "typeof",
  "var", "void", "while", "with", "yield",
]

/// The `#script(...)` of the getter and the setter of a property binding written in JavaScript, with the
/// JavaScript parameter of the setter, or `nil` when it isn't one: a getter-only computed property whose
/// getter is only `#script`, or a computed property with only a `get` and a `set` accessor, each only
/// `#script`.
internal func propertyScriptCalls(
  _ binding: PatternBindingSyntax
) -> (
  getter: any FreestandingMacroExpansionSyntax,
  setter: (call: any FreestandingMacroExpansionSyntax, parameter: String)?
)? {
  guard binding.initializer == nil, let accessorBlock = binding.accessorBlock else {
    return nil
  }
  switch accessorBlock.accessors {
  case .getter(let statements):
    return soleScriptCall(in: statements).map { ($0, nil) }
  case .accessors(let accessors):
    var getter: (any FreestandingMacroExpansionSyntax)?
    var setter: (call: any FreestandingMacroExpansionSyntax, parameter: String)?
    for accessor in accessors {
      guard let call = soleScriptCall(in: accessor.body?.statements) else {
        return nil
      }
      switch accessor.accessorSpecifier.tokenKind {
      case .keyword(.get):
        getter = call
      case .keyword(.set):
        setter = (call, scriptParameterName(of: accessor))
      default:
        return nil
      }
    }
    return getter.map { ($0, setter) }
  }
}

/// True for a member written in JavaScript: a function whose body is only `#script`, or a property
/// with one binding whose accessors are only `#script` (see `propertyScriptCalls`). The class macro
/// binds the script, and its member attribute role marks the member unavailable in Swift.
internal func isScriptMember(_ decl: some SyntaxProtocol) -> Bool {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    return functionScriptCall(funcDecl) != nil
  }
  if let varDecl = decl.as(VariableDeclSyntax.self), varDecl.bindings.count == 1,
    let binding = varDecl.bindings.first
  {
    return varDecl.bindingSpecifier.tokenKind == .keyword(.var) && propertyScriptCalls(binding) != nil
  }
  return false
}

/// How messages name a member written in JavaScript: a function with its argument labels, such as
/// `format(separator:)`, or the name of a property.
internal func scriptMemberDisplayName(of decl: some SyntaxProtocol) -> String? {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    let labels = funcDecl.signature.parameterClause.parameters.map { "\(withoutBackticks($0.firstName.text)):" }
    return "\(withoutBackticks(funcDecl.name.text))(\(labels.joined()))"
  }
  if let identifier = decl.as(VariableDeclSyntax.self)?.bindings.first?.pattern.as(IdentifierPatternSyntax.self) {
    return withoutBackticks(identifier.identifier.text)
  }
  return nil
}

/// The message of the `fatalError` that `#script` expands to, and of the attribute that makes the
/// member unavailable in Swift.
internal func scriptMemberUnavailableMessage(for name: String?) -> String {
  return name.map { "'\($0)' is implemented in JavaScript" } ?? "This member is implemented in JavaScript"
}

/// The attribute that the member attribute role of a class macro adds to a member written in
/// JavaScript, so that a use in Swift is a compile error and never reaches the `fatalError` of
/// `#script`.
internal func scriptMemberUnavailableAttribute(for member: some SyntaxProtocol) -> AttributeSyntax {
  let message = swiftStringLiteral(scriptMemberUnavailableMessage(for: scriptMemberDisplayName(of: member)))
  return "@available(*, unavailable, message: \(raw: message))"
}

/// A use of `#script` in a member, and whether it's in a closure.
private struct ScriptCall {
  let node: Syntax
  let isInClosure: Bool
}

/// The uses of `#script` in `node`, outside the types declared in it, which aren't binding classes.
private func scriptCalls(in node: some SyntaxProtocol) -> [ScriptCall] {
  let finder = ScriptCallFinder(viewMode: .sourceAccurate)
  finder.walk(node)
  return finder.calls
}

/// The uses of `#script` outside a closure, which aren't reported as a use in a closure.
private func directScriptCalls(in node: some SyntaxProtocol) -> [Syntax] {
  return scriptCalls(in: node).filter { !$0.isInClosure }.map(\.node)
}

/// Collects the uses of `#script`, as an expression or in a statement position. It doesn't enter a type
/// or an extension: `#script` reports a use there, since it isn't in a binding class.
private final class ScriptCallFinder: SyntaxAnyVisitor {
  private(set) var calls: [ScriptCall] = []
  private var closureDepth = 0

  override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
    if node.macroName.text == scriptMacroName {
      calls.append(ScriptCall(node: Syntax(node), isInClosure: closureDepth > 0))
    }
    return .visitChildren
  }

  override func visit(_ node: MacroExpansionDeclSyntax) -> SyntaxVisitorContinueKind {
    if node.macroName.text == scriptMacroName {
      calls.append(ScriptCall(node: Syntax(node), isInClosure: closureDepth > 0))
    }
    return .visitChildren
  }

  override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
    closureDepth += 1
    return .visitChildren
  }

  override func visitPost(_ node: ClosureExprSyntax) {
    closureDepth -= 1
  }

  override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
    return node.isProtocol(DeclGroupSyntax.self) ? .skipChildren : .visitChildren
  }
}

/// True when `node` uses `#script` anywhere. The class macro leaves such a member out of the binding when
/// it isn't a member written in JavaScript, since its body or getter traps.
internal func containsScriptCall(_ node: some SyntaxProtocol) -> Bool {
  return !scriptCalls(in: node).isEmpty
}

/// True when the class macro leaves a `@JS` member out of the binding and out of the conformance
/// assertions because of `#script`: the member uses `#script` but isn't written in JavaScript, or one of
/// its scripts isn't a string literal. The class macro or `#script` reports both.
internal func isLeftOutForScript(_ decl: some DeclSyntaxProtocol) -> Bool {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    if let call = functionScriptCall(funcDecl) {
      return scriptSource(of: call) == nil
    }
    return containsScriptCall(funcDecl)
  }
  if let varDecl = decl.as(VariableDeclSyntax.self), containsScriptCall(varDecl) {
    guard isScriptMember(varDecl), let calls = varDecl.bindings.first.flatMap(propertyScriptCalls) else {
      return true
    }
    if let setter = calls.setter, scriptSource(of: setter.call) == nil {
      return true
    }
    return scriptSource(of: calls.getter) == nil
  }
  return false
}

/// Reports the uses of `#script` in a class body that aren't the body of a member written in
/// JavaScript. The class macro reads the whole body, so it reports them with any compiler, unlike
/// `ScriptMacro`, which sees only its lexical context:
/// - `#script` in a closure, in an initializer, or in a member without `@JS`;
/// - `#script` in a declaration other than a function or a property, such as a subscript;
/// - `#script` next to other statements, inside another expression or statement, or outside the body,
///   such as in a default value of a parameter;
/// - `#script` in the initial value of a stored property, or in a property observer;
/// - a property with one accessor written in JavaScript and one in Swift;
/// - `#script` in a declaration with more than one binding.
///
/// A type declared in the body isn't a binding class, and `#script` reports a use in it.
internal func diagnoseScriptMembers(in memberBlock: MemberBlockSyntax, in context: some MacroExpansionContext) {
  for member in flattenedMembers(memberBlock.members) {
    let decl = member.decl
    guard !decl.isProtocol(DeclGroupSyntax.self) else {
      continue
    }
    let calls = scriptCalls(in: decl)
    for call in calls where call.isInClosure {
      context.diagnose(Diagnostic(node: call.node, message: ScriptMemberMessage.closure))
    }
    let direct = calls.filter { !$0.isInClosure }.map(\.node)
    guard !direct.isEmpty else {
      continue
    }
    if decl.is(InitializerDeclSyntax.self) {
      diagnose(direct, .initializer, in: context)
      continue
    }
    guard decl.is(FunctionDeclSyntax.self) || decl.is(VariableDeclSyntax.self) else {
      diagnose(direct, .unsupportedDeclaration, in: context)
      continue
    }
    guard memberHasJSAttribute(decl) else {
      diagnose(direct, .missingJS, in: context)
      continue
    }
    if let funcDecl = decl.as(FunctionDeclSyntax.self) {
      let body = functionScriptCall(funcDecl).map { Syntax(fromProtocol: $0).id }
      diagnose(direct.filter { $0.id != body }, .notOnlyStatement, in: context)
      continue
    }
    let varDecl = decl.cast(VariableDeclSyntax.self)
    guard varDecl.bindings.count == 1, let binding = varDecl.bindings.first else {
      diagnose(direct, .multipleBindings, in: context)
      continue
    }
    if let initializer = binding.initializer {
      diagnose(directScriptCalls(in: initializer), .storedProperty, in: context)
    }
    guard let accessorBlock = binding.accessorBlock else {
      continue
    }
    switch accessorBlock.accessors {
    case .getter(let statements):
      if soleScriptCall(in: statements) == nil {
        diagnose(directScriptCalls(in: statements), .notOnlyStatement, in: context)
      }
    case .accessors(let accessors):
      diagnoseScriptAccessors(accessors, in: context)
    }
  }
}

/// Reports each use of `#script` in the body of an `@ExpoView` or `@ViewState` class. A view binds only
/// members written in Swift. The lexical context of `#script` can leave out the class (see `ScriptMacro`), so
/// the class macro, which reads the whole body, reports the uses instead, and leaves out the members that have
/// them (see `viewMembers(of:macroName:viewAttribute:overridesBase:in:)`).
internal func diagnoseScriptCallsInView(
  in memberBlock: MemberBlockSyntax,
  macroName: String = "@ExpoView",
  in context: some MacroExpansionContext
) {
  let message: ScriptMemberMessage = macroName == "@ViewState" ? .inViewState : .inView
  for member in flattenedMembers(memberBlock.members) where !member.decl.isProtocol(DeclGroupSyntax.self) {
    diagnose(scriptCalls(in: member.decl).map(\.node), message, in: context)
  }
}

private func diagnose(_ calls: [Syntax], _ message: ScriptMemberMessage, in context: some MacroExpansionContext) {
  for call in calls {
    context.diagnose(Diagnostic(node: call, message: message))
  }
}

/// Reports `#script` in a property observer, a `get` or `set` accessor that uses `#script` next to other
/// statements, and a property whose `get` and `set` aren't both written in JavaScript.
private func diagnoseScriptAccessors(_ accessors: AccessorDeclListSyntax, in context: some MacroExpansionContext) {
  var scriptAccessors: [AccessorDeclSyntax] = []
  var nativeAccessors: [AccessorDeclSyntax] = []
  for accessor in accessors {
    let calls = accessor.body.map { directScriptCalls(in: $0) } ?? []
    switch accessor.accessorSpecifier.tokenKind {
    case .keyword(.get), .keyword(.set):
      if soleScriptCall(in: accessor.body?.statements) != nil {
        scriptAccessors.append(accessor)
      } else if calls.isEmpty {
        nativeAccessors.append(accessor)
      } else {
        diagnose(calls, .notOnlyStatement, in: context)
      }
    case .keyword(.willSet), .keyword(.didSet):
      diagnose(calls, .observer, in: context)
    default:
      diagnose(calls, .notOnlyStatement, in: context)
    }
  }
  guard !scriptAccessors.isEmpty else {
    return
  }
  for accessor in nativeAccessors {
    context.diagnose(Diagnostic(node: accessor.accessorSpecifier, message: ScriptMemberMessage.mixedAccessors))
  }
}

private enum ScriptMemberMessage: String, ExpoDiagnosticMessage {
  case notOnlyStatement
  case closure
  case initializer
  case unsupportedDeclaration
  case missingJS
  case storedProperty
  case observer
  case mixedAccessors
  case multipleBindings
  case inView
  case inViewState

  var message: String {
    switch self {
    case .notOnlyStatement:
      return
        "#script must be the only statement of the body of a @JS function, or of the getter or setter of a @JS property. The script replaces the whole member in JavaScript, so the member can't run Swift code too"
    case .closure:
      return
        "#script can't be used in a closure. It must be the only statement of the body of a @JS function, or of the getter or setter of a @JS property"
    case .initializer:
      return
        "#script can't be the body of an initializer: JavaScript constructs an instance with the native initializer. Write a static @JS function in JavaScript instead"
    case .unsupportedDeclaration:
      return
        "#script works only in a @JS function or property: the class macro binds no other declaration to JavaScript"
    case .missingJS:
      return
        "#script works only in a @JS member: the class macro binds only the @JS members, so JavaScript wouldn't get this one. Add @JS to the member"
    case .storedProperty:
      return
        "#script can't be the initial value of a stored property: Swift runs the initial value for each instance, and a stored property can't be unavailable in Swift. Make the property computed, such as 'var name: String { #script(\"return ...;\") }'"
    case .observer:
      return
        "#script can't be in a property observer: a property with observers is stored. Make the property computed, with #script in its getter"
    case .mixedAccessors:
      return
        "A @JS property written in JavaScript needs #script in both its getter and its setter: JavaScript calls the scripts, so it can't call a Swift accessor of the same property"
    case .multipleBindings:
      return "Declare a @JS property written in JavaScript on its own, with one name in the declaration"
    case .inView:
      return
        "#script works only in a @JS member of an @ExpoModule, @SharedObject or @JSClass class: @ExpoView doesn't bind members written in JavaScript. Write the member in Swift"
    case .inViewState:
      return
        "#script works only in a @JS member of an @ExpoModule, @SharedObject or @JSClass class: @ViewState doesn't bind members written in JavaScript. Write the member in Swift"
    }
  }

  var id: String {
    switch self {
    case .notOnlyStatement:
      return "script-not-only-statement"
    case .closure:
      return "script-in-closure"
    case .initializer:
      return "script-in-initializer"
    case .unsupportedDeclaration:
      return "script-in-unsupported-declaration"
    case .missingJS:
      return "script-without-js"
    case .storedProperty:
      return "script-stored-property"
    case .observer:
      return "script-in-observer"
    case .mixedAccessors:
      return "script-mixed-accessors"
    case .multipleBindings:
      return "script-multiple-bindings"
    case .inView, .inViewState:
      return "script-in-view"
    }
  }

  var severity: DiagnosticSeverity {
    return .error
  }
}
