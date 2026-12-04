import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Member macro applied to a `SharedObject` subclass, direct or not (a `SharedRef<T>` subclass too).
/// Scans the class body for declarations marked with `@JS` and binds them directly through overrides of
/// the `SharedObject` hooks core calls when it builds the JavaScript class. The class's JavaScript name
/// is emitted as a `_jsName` override, and its place in the JavaScript class chain as `_jsClassType` and
/// `_jsSuperclassType` overrides.
///
///   @SharedObject
///   public final class Cache: SharedObject {
///     @JS
///     init(name: String) { self.name = name }
///
///     @JS
///     func get(_ key: String) -> String? { ... }
///
///     @JS
///     var size: Int { 42 }
///   }
///
/// The companion `@ExpoModule(classes: [Cache.self])` registers the class with the module, which
/// exposes it in its JavaScript object.
///
/// As an extension macro, it adds an `AnySharedObject` conformance when the class doesn't conform
/// yet, and an `@unchecked Sendable` conformance when the class isn't `Sendable` yet.
///
/// The members and their attributes come from `JSClassExpansion`. This macro adds what is specific to
/// shared objects: the check for a superclass, the receiver of an instance binding, and the
/// `AnySharedObject` conformance.
public struct SharedObjectMacro: MemberMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      throw MacroExpansionErrorMessage("@SharedObject can only be applied to a class")
    }
    // `@JSClass` adds nothing to a class with this macro, so this one reports the class.
    if let jsClassAttribute = classDecl.attributes.firstAttribute(named: "JSClass") {
      throw DiagnosticsError(diagnostics: [bothMacrosDiagnostic(for: jsClassAttribute)])
    }
    diagnoseNonPublicClass(
      classDecl,
      macroName: "@SharedObject",
      reason: "export it",
      idPrefix: "sharedobject",
      in: context
    )

    // A class without an inheritance clause has no superclass, so it can't be a `SharedObject`. Any
    // other superclass isn't checked: the macro sees only this declaration, so it can't tell an
    // indirect subclass (`class Thumbnail: ImageRef`) from an unrelated class. The compiler reports a
    // class that isn't a `SharedObject` subclass on the `_jsName` override, which is always emitted.
    if classDecl.inheritanceClause == nil {
      throw DiagnosticsError(diagnostics: [missingBaseClassDiagnostic(for: classDecl)])
    }
    if inheritsFromViewState(classDecl),
      !classDecl.attributes.contains(where: isMainActorAttribute)
    {
      throw DiagnosticsError(diagnostics: [missingMainActorDiagnostic(for: classDecl)])
    }
    let typeName = classDecl.name.text

    // A superclass other than `SharedObject`, `SharedRef`, or `ViewState<...>` may be another
    // `@SharedObject` class, whose JavaScript class is up the prototype chain of this class's prototype
    // and constructor.
    //
    // A synchronous instance binding recovers its receiver with `native(from:in:as:)`, which reads the
    // native state that pairs a shared object with its JavaScript object, or resolves a mounted SwiftUI
    // view's `ViewState` from `__nativeTag` when called on a React host instance. Instance `@MainActor`
    // functions use `SharedObject.reference(from:in:as:)` instead so a view state is resolved after
    // hopping to the main actor.
    let expansion = JSClassExpansion(
      classDecl: classDecl,
      macroAttribute: node,
      macroName: "@SharedObject",
      instanceUnwrapStatement:
        "let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: \(typeName).self)",
      mayInheritJSMembers:
        !inheritsFromAny(classDecl, names: ["SharedObject", "SharedRef"]) && !inheritsFromViewState(classDecl),
      // A shared object always has a `SharedObject` superclass, which implements the hooks.
      isRoot: false,
      // Core creates the JavaScript object of a shared object that native code returns.
      instancesComeFromConstructor: false,
      supportsMainActorFunctions: true
    )
    return try expansion.members(in: context)
  }
}

extension SharedObjectMacro: MemberAttributeMacro {
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingAttributesFor member: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [AttributeSyntax] {
    JSClassExpansion.memberAttributes(for: member, enclosedBy: declaration)
  }
}

extension SharedObjectMacro: ExtensionMacro {
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    var extensions: [ExtensionDeclSyntax] = []
    if let conformance = anySharedObjectExtension(for: type, of: declaration, conformingTo: protocols) {
      extensions.append(conformance)
    }
    if let sendable = uncheckedSendableExtension(for: type, of: declaration, conformingTo: protocols) {
      extensions.append(sendable)
    }
    return extensions
  }
}

/// The `AnySharedObject` conformance that `@SharedObject` adds to its class, or `nil` when the class
/// already conforms. The compiler leaves `AnySharedObject` out of `protocols` when the class conforms,
/// also through a superclass, as every subclass of `SharedObject` does. The inheritance clause is
/// checked too, so that `expand`, which passes every declared conformance, gives the same result for a
/// class that names `SharedObject`, `SharedRef` or `AnySharedObject`, also as
/// `nonisolated AnySharedObject`. `expand` can't see that an indirect subclass
/// (`class Thumbnail: ImageRef`) conforms, so it reports the conformance for it.
///
/// The extension is empty. Only a class that has no `SharedObject` superclass gets it, and the macro
/// emits the hooks of every class as overrides of `SharedObject` members, so such a class doesn't
/// compile. The conformance is `nonisolated`, so core can use it on any thread also when the module
/// builds with `-default-isolation MainActor`.
private func anySharedObjectExtension(
  for type: some TypeSyntaxProtocol,
  of declaration: some DeclGroupSyntax,
  conformingTo protocols: [TypeSyntax]
) -> ExtensionDeclSyntax? {
  guard protocols.contains(where: { $0.trimmedDescription == "AnySharedObject" }),
    let classDecl = declaration.as(ClassDeclSyntax.self),
    !inheritsFromAny(classDecl, names: ["SharedObject", "SharedRef"]),
    !inheritsFromViewState(classDecl),
    !inheritsProtocol(named: "AnySharedObject", in: classDecl)
  else {
    return nil
  }
  let conformance: DeclSyntax = "extension \(type.trimmed): nonisolated AnySharedObject {}"
  return conformance.cast(ExtensionDeclSyntax.self)
}

/// The error for a `@SharedObject` class without an inheritance clause, with a fix-it that makes it
/// inherit from `SharedObject`: `class Cache {` becomes `class Cache: SharedObject {`, and
/// `class Box<T> {` becomes `class Box<T>: SharedObject {`.
private func missingBaseClassDiagnostic(for classDecl: ClassDeclSyntax) -> Diagnostic {
  let name = classDecl.name
  let clause = InheritanceClauseSyntax(
    colon: .colonToken(trailingTrivia: .space),
    inheritedTypes: InheritedTypeListSyntax([
      InheritedTypeSyntax(type: TypeSyntax(IdentifierTypeSyntax(name: .identifier("SharedObject"))))
    ])
  )
  let fixIt = FixIt(
    message: SharedObjectFixItMessage("Inherit from 'SharedObject'", id: "sharedobject-add-base-class"),
    changes: [
      .replace(
        oldNode: Syntax(classDecl),
        newNode: Syntax(insertingInheritanceClause(clause, into: classDecl))
      )
    ]
  )
  return Diagnostic(
    node: name,
    message: SharedObjectDiagnosticMessage(
      "@SharedObject class '\(name.text)' must inherit from 'SharedObject', directly or through another class such as 'SharedRef'. Add ': SharedObject' to the class declaration",
      id: "sharedobject-missing-base-class"
    ),
    fixIts: [fixIt]
  )
}

/// The error for a `@SharedObject` subclass of `ViewState` that doesn't spell out `@MainActor`, with a
/// fix-it that adds `@MainActor` to the class declaration. Macros see only the syntax tree, so explicit
/// `@MainActor` makes the class's isolation visible to tools and readers alike.
private func missingMainActorDiagnostic(for classDecl: ClassDeclSyntax) -> Diagnostic {
  let name = classDecl.name
  let position = classDecl.positionAfterSkippingLeadingTrivia
  let indentation = lastLineIndentation(of: classDecl.leadingTrivia)
  let separatedByNewline =
    classDecl.attributes.first.map(isSeparatedByNewlineFromNextOriginalToken) ?? false
  let insertion = separatedByNewline ? "@MainActor\n\(indentation)" : "@MainActor "
  let fixIt = FixIt(
    message: SharedObjectFixItMessage("Add '@MainActor'", id: "sharedobject-add-main-actor"),
    changes: [.replaceText(range: position..<position, with: insertion, in: Syntax(classDecl))]
  )
  return Diagnostic(
    node: name,
    message: SharedObjectDiagnosticMessage(
      "@SharedObject class '\(name.text)' inherits from 'ViewState', which is isolated to '@MainActor'. Add '@MainActor' to the class declaration so the macro binds its @JS functions on the main actor",
      id: "sharedobject-view-state-missing-main-actor"
    ),
    fixIts: [fixIt]
  )
}

private func lastLineIndentation(of trivia: Trivia) -> String {
  let pieces = Array(trivia.pieces)
  let tail: ArraySlice<TriviaPiece>
  if let newlineIndex = pieces.lastIndex(where: \.isNewline) {
    tail = pieces[(newlineIndex + 1)...]
  } else {
    tail = pieces[...]
  }
  var indent = ""
  for piece in tail {
    switch piece {
    case .spaces(let count):
      indent += String(repeating: " ", count: count)
    case .tabs(let count):
      indent += String(repeating: "\t", count: count)
    default:
      return ""
    }
  }
  return indent
}

/// The error for a class with both `@SharedObject` and `@JSClass`, with a fix-it that removes `@JSClass`.
private func bothMacrosDiagnostic(for attribute: AttributeSyntax) -> Diagnostic {
  let fixIt = FixIt(
    message: SharedObjectFixItMessage("Remove '@JSClass'", id: "sharedobject-remove-jsclass"),
    changes: removalChanges(of: attribute)
  )
  return Diagnostic(
    node: attribute,
    message: SharedObjectDiagnosticMessage(
      "A @SharedObject class can't also have @JSClass: @SharedObject gives the class its JavaScript class. Remove @JSClass",
      id: "sharedobject-with-jsclass"
    ),
    fixIts: [fixIt]
  )
}

private struct SharedObjectDiagnosticMessage: ExpoDiagnosticMessage {
  let message: String
  let id: String
  let severity: DiagnosticSeverity = .error

  init(_ message: String, id: String) {
    self.message = message
    self.id = id
  }
}

private struct SharedObjectFixItMessage: FixItMessage {
  let message: String
  let fixItID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.fixItID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}
