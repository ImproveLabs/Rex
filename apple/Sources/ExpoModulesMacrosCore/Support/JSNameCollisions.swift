import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// Reports each `@JS` member whose JavaScript name or symbol an earlier `@JS` member already binds on the
/// same JavaScript object. A symbol never collides with a string name. Pass the members of one object only: a shared object's static members bind onto
/// the constructor and its instance members onto the prototype, so the two sets are checked separately.
internal func diagnoseJSNameCollisions(
  functions: [JSFunction],
  properties: [JSProperty],
  in context: some MacroExpansionContext
) {
  // Each member binds with its own `setProperty` or `defineProperty` call, so of two members with one
  // name, JavaScript would reach only one. Members are compared in source order, so the error lands on
  // every member after the first, whichever kind each one is.
  let members = functions.map(BoundMember.init(function:)) + properties.map(BoundMember.init(property:))
  var firstMembers: [JSMemberKey: BoundMember] = [:]

  for member in members.sorted(by: { $0.nameToken.position < $1.nameToken.position }) {
    guard let first = firstMembers[member.key] else {
      firstMembers[member.key] = member
      continue
    }
    let renaming =
      first.renaming == member.renaming ? first.renaming : "\(first.renaming) or \(member.renaming)"
    context.diagnose(
      Diagnostic(
        node: member.nameToken,
        message: JSNameCollisionMessage(
          "The JavaScript \(member.keyKind) '\(member.key.description)' is already bound by an earlier \(first.kind). A JavaScript object holds one member per \(member.keyKind), so JavaScript could reach only one of them. Give one of them another \(member.keyKind) with \(renaming)"
        ),
        notes: [
          Note(
            node: Syntax(first.nameToken),
            message: JSNameCollisionNote("'\(member.key.description)' is first bound here")
          )
        ]
      )
    )
  }
}

/// The JavaScript object that a set of `@JS` members binds onto, for `diagnoseReservedJSNames`.
internal enum JSBindingTarget {
  /// The module object of an `@ExpoModule` class.
  case module
  /// The prototype of a shared object class, which holds the instance members.
  case prototype
  /// The constructor of a shared object class, which holds the static members.
  case constructor

  /// The names that JavaScript already gives a meaning on this object, with what binding a member
  /// under one would break.
  var reservedNames: [String: String] {
    let proto = "setting '__proto__' on an object replaces its prototype instead of adding a member"
    switch self {
    case .module:
      return ["__proto__": proto]
    case .prototype:
      return [
        "__proto__": proto,
        "constructor": "a member named 'constructor' replaces the prototype's reference to the class",
      ]
    case .constructor:
      return [
        "__proto__": proto,
        "prototype": "a static member named 'prototype' replaces the prototype that holds the instance members",
      ]
    }
  }
}

/// Reports each `@JS` member whose JavaScript name JavaScript already gives a meaning on the object that
/// the member binds onto, such as `constructor` on a shared object's prototype.
internal func diagnoseReservedJSNames(
  functions: [JSFunction],
  properties: [JSProperty],
  on target: JSBindingTarget,
  in context: some MacroExpansionContext
) {
  let members = functions.map(BoundMember.init(function:)) + properties.map(BoundMember.init(property:))
  for member in members {
    // A symbol key never means anything else on the object.
    guard case .name(let jsName) = member.key, let reason = target.reservedNames[jsName] else {
      continue
    }
    context.diagnose(
      Diagnostic(
        node: member.nameToken,
        message: ReservedJSNameMessage(
          "The JavaScript name '\(jsName)' can't be bound: \(reason). Give the \(member.kind) another name with \(member.renaming)"
        )
      )
    )
  }
}

/// Reports any `@JS` member nested inside an `#if` block of a class body. `@ExpoModule`,
/// `@SharedObject`, and `@JSClass` inspect only top-level members of the class body, so a `@JS`
/// member inside `#if` would otherwise be silently omitted from JavaScript.
internal func diagnoseJSInIfConfig(in memberBlock: MemberBlockSyntax, in context: some MacroExpansionContext) {
  for member in memberBlock.members {
    guard let ifConfig = member.decl.as(IfConfigDeclSyntax.self) else {
      continue
    }
    for clause in ifConfig.clauses {
      guard case .decls(let declarations) = clause.elements else {
        continue
      }
      for nested in flattenedMembers(declarations) {
        guard let attribute = memberAttributes(of: nested.decl).firstAttribute(named: "JS") else {
          continue
        }
        context.diagnose(
          Diagnostic(
            node: attribute,
            message: JSInIfConfigMessage(
              "A @JS member can't be declared inside '#if': @ExpoModule, @SharedObject and @JSClass bind only top-level members of the class body, so this member wouldn't be bound to JavaScript. Move the '#if' inside the member body instead"
            )
          )
        )
      }
    }
  }
}

/// Reports each `@Event` property of a class body whose JavaScript event name an earlier `@Event`
/// property already uses. Both properties emit under that name, so a listener can't tell which one fired.
internal func diagnoseEventNameCollisions(in memberBlock: MemberBlockSyntax, in context: some MacroExpansionContext) {
  var firstEvents: [String: TokenSyntax] = [:]

  for member in memberBlock.members {
    guard let varDecl = member.decl.as(VariableDeclSyntax.self),
      let attribute = varDecl.attributes.firstAttribute(named: "Event"),
      let jsName = eventJSName(of: varDecl, attribute: attribute),
      let nameToken = varDecl.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier
    else {
      continue
    }
    guard let first = firstEvents[jsName] else {
      firstEvents[jsName] = nameToken
      continue
    }
    context.diagnose(
      Diagnostic(
        node: nameToken,
        message: EventNameCollisionMessage(
          "The event name '\(jsName)' is already used by the earlier @Event '\(first.text)'. Both properties emit the same event, so a JavaScript listener can't tell them apart. Give one of them another name with @Event(\"...\")"
        ),
        notes: [
          Note(
            node: Syntax(first),
            message: JSNameCollisionNote("'\(jsName)' is first used here", id: "event-name-collision-first")
          )
        ]
      )
    )
  }
}

private struct BoundMember {
  let key: JSMemberKey
  /// How the message names the member, such as `@JS function`.
  let kind: String
  /// The spelling that gives the member another JavaScript name.
  let renaming: String
  let nameToken: TokenSyntax

  init(function: JSFunction) {
    // A `.withAsync` variant takes its JavaScript name from the option, not from `@JS("...")`.
    self.key = function.key
    self.kind = function.isAsyncVariant ? "'.withAsync' variant" : "@JS function"
    self.renaming = function.isAsyncVariant ? ".withAsync(\"...\")" : Self.renaming(of: function.key)
    self.nameToken = function.nameToken
  }

  init(property: JSProperty) {
    self.key = property.key
    self.kind = "@JS property"
    self.renaming = Self.renaming(of: property.key)
    self.nameToken = property.nameToken
  }

  /// How the message names the key: `name` or `symbol`.
  var keyKind: String {
    return key.isSymbol ? "symbol" : "name"
  }

  private static func renaming(of key: JSMemberKey) -> String {
    return key.isSymbol ? "@JS(symbol: ...)" : "@JS(\"...\")"
  }
}

private struct JSNameCollisionMessage: DiagnosticMessage {
  let message: String
  let diagnosticID = MessageID(domain: "ExpoModulesMacros", id: "js-name-collision")
  let severity: DiagnosticSeverity = .error

  init(_ message: String) {
    self.message = message
  }
}

private struct ReservedJSNameMessage: DiagnosticMessage {
  let message: String
  let diagnosticID = MessageID(domain: "ExpoModulesMacros", id: "js-reserved-name")
  let severity: DiagnosticSeverity = .error

  init(_ message: String) {
    self.message = message
  }
}

private struct JSInIfConfigMessage: DiagnosticMessage {
  let message: String
  let diagnosticID = MessageID(domain: "ExpoModulesMacros", id: "js-in-if-config")
  let severity: DiagnosticSeverity = .error

  init(_ message: String) {
    self.message = message
  }
}

private struct EventNameCollisionMessage: DiagnosticMessage {
  let message: String
  let diagnosticID = MessageID(domain: "ExpoModulesMacros", id: "event-name-collision")
  let severity: DiagnosticSeverity = .warning

  init(_ message: String) {
    self.message = message
  }
}

private struct JSNameCollisionNote: NoteMessage {
  let message: String
  let noteID: MessageID

  init(_ message: String, id: String = "js-name-collision-first") {
    self.message = message
    self.noteID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}
