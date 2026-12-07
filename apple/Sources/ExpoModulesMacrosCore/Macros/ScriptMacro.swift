import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// `#script("...")`, the body of a `@JS` function, or of the getter or setter of a `@JS` property, that is
/// written in JavaScript. The string is the body of a JavaScript function with the parameters of the
/// Swift member:
///
///   @JS
///   func format(separator: String) -> String {
///     #script("return this.titles.join(separator);")
///   }
///
///   @JS(symbol: .toStringTag)
///   var tag: String {
///     #script("return this.constructor.name;")
///   }
///
/// The macro returns `Never` and expands to `fatalError(...)`, so the body type-checks for any return
/// type. It doesn't bind anything itself: `@ExpoModule`, `@SharedObject` and `@JSClass` read the body
/// from the member, evaluate the function in their decorate hook and bind it, and mark the member
/// unavailable in Swift (see `ScriptMembers.swift`). So nothing reaches the `fatalError`.
///
/// The macro reports a body that isn't one string literal, and a use outside a binding class when its
/// lexical context shows one. The class macros and `@JS` report the other misuses (see
/// `diagnoseScriptMembers`).
public struct ScriptMacro: ExpressionMacro {
  public static func expansion(
    of node: some FreestandingMacroExpansionSyntax,
    in context: some MacroExpansionContext
  ) throws -> ExprSyntax {
    let member = diagnoseLexicalContext(of: node, in: context)
    if scriptSource(of: node) == nil {
      context.diagnose(Diagnostic(node: node, message: ScriptMessage.literal))
    }
    let message = scriptMemberUnavailableMessage(for: member.flatMap { scriptMemberDisplayName(of: $0) })
    return "fatalError(\(raw: swiftStringLiteral(message)))"
  }
}

/// Reports a use of `#script` outside a binding class, and returns the member that it's in, which names
/// the member in the `fatalError`.
///
/// The lexical context differs between compilers: Swift 6.4 passes the property of a getter or setter,
/// and the compiler of Xcode 26.4 passes a different context there. So this reports only what every
/// compiler shows: an innermost type or extension that isn't a binding class, or a function or property
/// outside any type. An empty
/// context, or one with only an accessor, isn't reported. The class macros read the whole class body, so
/// they report the misuses in a binding class, such as a member without `@JS` (see
/// `diagnoseScriptMembers`). `@ExpoView` reports each use in a UIKit view, also in an accessor (see
/// `diagnoseScriptCallsInView`), so this doesn't report a use there.
private func diagnoseLexicalContext(
  of node: some FreestandingMacroExpansionSyntax,
  in context: some MacroExpansionContext
) -> Syntax? {
  let contexts = context.lexicalContext
  let member = contexts.first {
    $0.is(FunctionDeclSyntax.self) || $0.is(VariableDeclSyntax.self) || $0.is(InitializerDeclSyntax.self)
  }
  if let enclosingType = contexts.first(where: { $0.isProtocol(DeclGroupSyntax.self) }) {
    if !isBindingClass(enclosingType) && !isViewMemberClass(enclosingType) {
      context.diagnose(Diagnostic(node: node, message: ScriptMessage.outsideBindingClass))
    }
  } else if member != nil {
    context.diagnose(Diagnostic(node: node, message: ScriptMessage.outsideBindingClass))
  }
  return member
}

private enum ScriptMessage: String, ExpoDiagnosticMessage {
  case literal
  case outsideBindingClass

  var message: String {
    switch self {
    case .literal:
      return
        "#script takes the JavaScript body as one string literal without interpolation: the class macro copies the body into the hook that binds the members, which runs without an instance"
    case .outsideBindingClass:
      return
        "#script works only in a @JS member of an @ExpoModule, @SharedObject or @JSClass class, whose macro binds the script to JavaScript"
    }
  }

  var id: String {
    switch self {
    case .literal:
      return "script-literal"
    case .outsideBindingClass:
      return "script-outside-binding-class"
    }
  }

  var severity: DiagnosticSeverity {
    return .error
  }
}
