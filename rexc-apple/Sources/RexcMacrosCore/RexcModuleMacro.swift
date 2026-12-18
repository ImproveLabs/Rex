import ExpoModulesMacrosCore
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

// `@RexcModule` marks the class that implements a Spec (`@RexcModule public final class X: XSpec`). The Spec's macro
// (`RexcSpecMacro.swift`) binds the members and events; this one gives the class what only the class can hold (the
// event dispatcher, the initializer Rexc creates it with, Expo's registration) and exports its vtable symbol.

/// `@RexcModule` in a build with expo-modules-core: Expo's `@ExpoModule` expansion of the class (for its own `@JS`
/// members, views and classes), computed by `ExpoModuleMacro` itself, whose JavaScript object first binds the Spec.
public struct RexcExpoModuleMacro {}

/// `@RexcModule` in a build without expo-modules-core.
public struct RexcModuleMacro {}

// MARK: - Member role

extension RexcExpoModuleMacro: MemberMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      throw MacroExpansionErrorMessage("@RexcModule can only be applied to a class")
    }
    let rewrite = RexcRewrite.module(classDecl, forExpo: true)
    let mapped = RexcMappedContext(base: context, rewrites: [rewrite])
    let rewrittenClass = rewrite.rewritten.as(ClassDeclSyntax.self)!
    let expoAttribute = rewrittenClass.attributes.first {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "ExpoModule"
    }!.as(AttributeSyntax.self)!
    let expo = try ExpoModuleMacro.expansion(
      of: expoAttribute,
      providingMembersOf: rewrittenClass,
      conformingTo: protocols,
      in: mapped
    )
    var members: [DeclSyntax] = []
    var decorates = false
    for decl in expo {
      // The module's name is the Spec's (`_rexcName`), not the class's.
      if let variable = decl.as(VariableDeclSyntax.self), variable.bindings.first?.pattern.trimmedDescription == "_jsName" {
        members.append("nonisolated public static var _jsName: String { _rexcName }")
        continue
      }
      // The class's own `@JS` members are bound after the Spec's.
      if let function = decl.as(FunctionDeclSyntax.self), function.name.text == "_decorateModule", let body = function.body {
        let call: CodeBlockItemSyntax = "try _rexcDecorateSpec(object: object, in: runtime)"
        let statements = CodeBlockItemListSyntax([call.with(\.trailingTrivia, .newline)] + Array(body.statements))
        members.append(DeclSyntax(function.with(\.body, body.with(\.statements, statements))))
        decorates = true
        continue
      }
      members.append(decl)
    }
    if !members.contains(where: { $0.as(VariableDeclSyntax.self)?.bindings.first?.pattern.trimmedDescription == "_jsName" }) {
      members.append("nonisolated public static var _jsName: String { _rexcName }")
    }
    if !decorates {
      members.append(
        """
        @JavaScriptActor
        public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          try _rexcDecorateSpec(object: object, in: runtime)
        }
        """
      )
    }
    members += rexcClassMembers(of: classDecl, forExpo: true, in: context)
    return members
  }
}

extension RexcModuleMacro: MemberMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      throw MacroExpansionErrorMessage("@RexcModule can only be applied to a class")
    }
    return rexcClassMembers(of: classDecl, forExpo: false, in: context)
  }
}

// MARK: - Member attribute role

extension RexcExpoModuleMacro: MemberAttributeMacro {
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingAttributesFor member: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [AttributeSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      return []
    }
    let classRewrite = RexcRewrite.module(classDecl, forExpo: true)
    let memberRewrite = RexcRewrite.member(member)
    let mapped = RexcMappedContext(base: context, rewrites: [classRewrite, memberRewrite])
    let rewrittenClass = classRewrite.rewritten.as(ClassDeclSyntax.self)!
    let expoAttribute = rewrittenClass.attributes.first {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "ExpoModule"
    }!.as(AttributeSyntax.self)!
    return try ExpoModuleMacro.expansion(
      of: expoAttribute,
      attachedTo: rewrittenClass,
      providingAttributesFor: memberRewrite.rewritten.as(DeclSyntax.self)!,
      in: mapped
    )
  }
}

// MARK: - Extension role

extension RexcExpoModuleMacro: ExtensionMacro {
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      return []
    }
    let rewrite = RexcRewrite.module(classDecl, forExpo: true)
    let mapped = RexcMappedContext(base: context, rewrites: [rewrite])
    let rewrittenClass = rewrite.rewritten.as(ClassDeclSyntax.self)!
    let expoAttribute = rewrittenClass.attributes.first {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "ExpoModule"
    }!.as(AttributeSyntax.self)!
    let rexcProtocols: Set<String> = ["RexcModule", "RexcExpoAttachable", "_SharedInstanceModule"]
    var extensions = try ExpoModuleMacro.expansion(
      of: expoAttribute,
      attachedTo: rewrittenClass,
      providingExtensionsOf: type,
      conformingTo: protocols.filter { !rexcProtocols.contains($0.trimmedDescription) },
      in: mapped
    )
    let subclassesModule = inheritedModuleType(of: classDecl) != nil
    // A subclass of `Module` is registered as itself, and Expo's registry asks it for the one instance; any other
    // module is registered through the `RexcExpoModule` adapter.
    let registration = subclassesModule ? "_SharedInstanceModule" : "RexcExpoAttachable"
    if protocols.contains(where: { $0.trimmedDescription == registration }) {
      extensions.append(DeclSyntax("extension \(type.trimmed): nonisolated \(raw: registration) {}").cast(ExtensionDeclSyntax.self))
    }
    // Rust calls the module from any thread. A subclass of `Module` states it, as a class that inherits an unchecked
    // conformance must; Expo's expansion gives the other modules their `Sendable`.
    let declaresSendable = classDecl.inheritanceClause?.inheritedTypes.contains { $0.type.trimmedDescription.hasSuffix("Sendable") } == true
    if subclassesModule && !declaresSendable {
      extensions.append(DeclSyntax("extension \(type.trimmed): @unchecked Swift.Sendable {}").cast(ExtensionDeclSyntax.self))
    }
    return extensions
  }
}

extension RexcModuleMacro: ExtensionMacro {
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    guard protocols.contains(where: { $0.trimmedDescription == "Sendable" }) else {
      return []
    }
    return [DeclSyntax("extension \(type.trimmed): @unchecked Sendable {}").cast(ExtensionDeclSyntax.self)]
  }
}

// MARK: - Peer role: the C symbol of the vtable

extension RexcExpoModuleMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    return vtableSymbol(for: declaration, in: context)
  }
}

extension RexcModuleMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    return vtableSymbol(for: declaration, in: context)
  }
}

/// `rexc_apple_<Class>_vtable`, which Rust refers to at link time. The table itself is the Spec's (`_rexcVTable`).
private func vtableSymbol(for declaration: some DeclSyntaxProtocol, in context: some MacroExpansionContext) -> [DeclSyntax] {
  guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
    return []
  }
  guard !context.lexicalContext.contains(where: { $0.isProtocol((any DeclGroupSyntax).self) }) else {
    context.diagnose(
      Diagnostic(
        node: classDecl.name,
        message: RexcDiagnostic(
          "A @RexcModule class must be declared at the top level of a file: Rust calls it through a C symbol, which Swift exports only from a global function",
          id: "rexcmodule-nested"
        )
      )
    )
    return []
  }
  let className = classDecl.name.trimmedDescription
  return [
    """
    @c(rexc_apple_\(raw: className)_vtable)
    nonisolated public func _rexcVTable_\(raw: className)() -> UnsafeRawPointer {
      return \(raw: className)._rexcVTable.pointer
    }
    """
  ]
}

// MARK: - The class's members

/// What the implementing class holds: its event dispatcher, the initializer Rexc creates it with, and with Expo its
/// registration. Reports what the class may no longer declare: a Rust-callable member or an event (both come from the
/// Rust declaration, through the Spec), and a class without a Spec.
func rexcClassMembers(of classDecl: ClassDeclSyntax, forExpo: Bool, in context: some MacroExpansionContext) -> [DeclSyntax] {
  let className = classDecl.name.trimmedDescription
  let inherited = classDecl.inheritanceClause?.inheritedTypes.map { $0.type.trimmedDescription } ?? []
  if !inherited.contains(where: { $0.hasSuffix("Spec") }) {
    context.diagnose(
      Diagnostic(
        node: classDecl.name,
        message: RexcDiagnostic(
          "A @RexcModule class implements the Spec Rexc generates from the module's Rust declaration: declare the module with #[rexc::module(swift = \"\(className)\")] in Rust, run rexc-codegen, and write 'final class \(className): \(className)Spec'",
          id: "rexcmodule-no-spec"
        )
      )
    )
  }
  for item in classDecl.memberBlock.members {
    for decl in flattenedDecls(item.decl) {
      if let attribute = attribute(named: "Event", of: decl) {
        context.diagnose(
          Diagnostic(
            node: attribute,
            message: RexcDiagnostic(
              "A Rexc module's events are declared in Rust: add '#[rexc(event)] fn \(memberName(decl) ?? "name")(payload: T);' to the module's trait, regenerate its Spec, and emit by calling the Spec's function",
              id: "rexc-event-outside-spec"
            )
          )
        )
      }
    }
  }

  let subclassesModule = inheritedModuleType(of: classDecl) != nil
  var emitted: [DeclSyntax] = []
  emitted.append("nonisolated public let _rexcEvents = RexcEventDispatcher(module: \(raw: className)._rexcName)")
  emitted.append("nonisolated public let _rexcInstalled = RexcInstalledClosures(module: \(raw: className)._rexcName)")
  if subclassesModule {
    // A subclass of `Module` keeps `BaseModule`'s `init(appContext:)`, `appContext` and `_eventDispatcher`. Rexc creates
    // it with `init(_detached:)`, which it inherits unless it declares a designated initializer of its own.
    if declaresDesignatedInit(classDecl) {
      emitted.append("nonisolated public override init(_detached: Void) { super.init(_detached: ()) }")
    }
    emitted.append("nonisolated public static func _rexcCreate() -> any RexcModule { \(raw: className)(_detached: ()) }")
    emitted.append("public typealias _RexcExpoModule = \(raw: className)")
    // The Spec's events reach JavaScript through `BaseModule`'s dispatcher.
    emitted.append("nonisolated public func _rexcConnect() { _rexcConnectExpoEvents() }")
  } else {
    if !declaresInit(classDecl) {
      emitted.append("nonisolated public required init() {}")
    }
    emitted.append("nonisolated public static func _rexcCreate() -> any RexcModule { \(raw: className)() }")
  }
  if forExpo && !subclassesModule {
    emitted.append(
      """
      nonisolated public func _rexcAttach(appContext: AppContext?) {
        self.appContext = appContext
      }
      """
    )
    emitted.append("public typealias _RexcExpoModule = RexcExpoModule<\(raw: className)>")
  }
  return emitted
}

/// A member, or the members of an `#if` block.
private func flattenedDecls(_ decl: DeclSyntax) -> [DeclSyntax] {
  guard let ifConfig = decl.as(IfConfigDeclSyntax.self) else { return [decl] }
  return ifConfig.clauses.flatMap { clause -> [DeclSyntax] in
    guard case .decls(let nested) = clause.elements else { return [] }
    return nested.flatMap { flattenedDecls($0.decl) }
  }
}

/// Whether the class declares a designated initializer, so it doesn't inherit `BaseModule`'s.
private func declaresDesignatedInit(_ classDecl: ClassDeclSyntax) -> Bool {
  classDecl.memberBlock.members.contains { item in
    guard let initDecl = item.decl.as(InitializerDeclSyntax.self) else { return false }
    return !initDecl.modifiers.contains { $0.name.tokenKind == .keyword(.convenience) }
  }
}

private func declaresInit(_ classDecl: ClassDeclSyntax) -> Bool {
  classDecl.memberBlock.members.contains { item in
    guard let initDecl = item.decl.as(InitializerDeclSyntax.self) else { return false }
    return initDecl.signature.parameterClause.parameters.isEmpty
  }
}

/// The inherited `Module` (`BaseModule`) type of a class, if any.
func inheritedModuleType(of classDecl: ClassDeclSyntax) -> InheritedTypeSyntax? {
  classDecl.inheritanceClause?.inheritedTypes.first {
    ["Module", "BaseModule", "ExpoModulesCore.Module", "ExpoModulesCore.BaseModule"].contains($0.type.trimmedDescription)
  }
}

// MARK: - `@Rexc`

/// `@Rexc` on a member: an error. A member Rust calls is declared in Rust, and the class implements its Spec's
/// requirement with a plain method.
public struct RexcMemberMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    let name = memberName(DeclSyntax(declaration)) ?? "member"
    context.diagnose(
      Diagnostic(
        node: node,
        message: RexcDiagnostic(
          "Rust-callable members are declared in Rust: add 'fn \(name)(&self, …)' to the module's #[rexc::module] trait, regenerate its Spec, and implement the Spec's requirement here without an attribute",
          id: "rexc-member-outside-spec"
        )
      )
    )
    return []
  }
}

// MARK: - Diagnostics

struct RexcDiagnostic: DiagnosticMessage {
  let message: String
  let diagnosticID: MessageID
  let severity: DiagnosticSeverity

  init(_ message: String, id: String, severity: DiagnosticSeverity = .error) {
    self.message = message
    self.diagnosticID = MessageID(domain: "RexcMacros", id: id)
    self.severity = severity
  }
}

struct RexcFixIt: FixItMessage {
  let message: String
  let fixItID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.fixItID = MessageID(domain: "RexcMacros", id: id)
  }
}

/// Reports the requirements of a Spec that Rexc can't bind. A generated Spec has none: each means a Spec edited by hand
/// or a declaration that rexc-codegen should have refused.
func diagnose(_ issues: [RexcMemberIssue], in context: some MacroExpansionContext) {
  for issue in issues {
    switch issue {
    case .javaScriptOnlyType(let type, let name):
      context.diagnose(Diagnostic(node: type, message: RexcDiagnostic("'\(name)' exists only in JavaScript, so Rust can't call a member that takes or returns it", id: "rexc-javascript-only-type")))
    case .closureType(let type):
      context.diagnose(Diagnostic(node: type, message: RexcDiagnostic("A member takes a closure only as a parameter, not optional and not inside another type: Rust passes one closure for it", id: "rexc-closure-type")))
    case .closureMustThrow(let type):
      context.diagnose(Diagnostic(node: type, message: RexcDiagnostic("A closure parameter that returns a value must be 'throws': when the Rust closure fails, panics or was dropped, the closure has no value to return", id: "rexc-closure-requires-throws")))
    case .closureTooWide(let type, let count):
      context.diagnose(Diagnostic(node: type, message: RexcDiagnostic("A closure parameter takes at most \(rexcMaxClosureArguments) arguments, as a Rust closure does, and this one takes \(count)", id: "rexc-closure-arity")))
    case .generic(let node):
      context.diagnose(Diagnostic(node: node, message: RexcDiagnostic("A Spec member can't be generic", id: "rexc-generic")))
    case .staticMember(let node):
      context.diagnose(Diagnostic(node: node, message: RexcDiagnostic("A Spec member must be an instance member", id: "rexc-static")))
    case .isolatedToActor(let attribute):
      context.diagnose(Diagnostic(node: attribute, message: RexcDiagnostic("A Spec member can't be isolated to '\(attribute.attributeName.trimmedDescription)': it runs only while JavaScript runs, which Rust can't count on", id: "rexc-isolated")))
    case .isolatedProperty(let attribute):
      context.diagnose(Diagnostic(node: attribute, message: RexcDiagnostic("A Spec property can't be isolated to '\(attribute.attributeName.trimmedDescription)': JavaScript reads a module property synchronously on its own thread", id: "rexc-isolated-property")))
    case .isolatedSync(let attribute):
      context.diagnose(Diagnostic(node: attribute, message: RexcDiagnostic("A Spec function isolated to '\(attribute.attributeName.trimmedDescription)' must be 'async': a blocking hop would deadlock a caller on that actor", id: "rexc-isolated-sync")))
    case .sharedRefPosition(let type):
      context.diagnose(Diagnostic(node: type, message: RexcDiagnostic("A SharedRef crosses to Rust only by itself, optional or not: as a parameter, a result or property (async too), a synchronous closure's parameter or result, or an event's payload", id: "rexc-shared-ref-position")))
    case .eventShape(let node, let name):
      context.diagnose(Diagnostic(node: node, message: RexcDiagnostic("The event '\(name)' takes at most one parameter, its payload", id: "rexc-event-shape")))
    case .fingerprint(let node, let name):
      context.diagnose(Diagnostic(node: node, message: RexcDiagnostic("@RexcSpec pins no fingerprint for '\(name)' (16 hexadecimal digits): regenerate the Spec with rexc-codegen", id: "rexc-spec-fingerprint")))
    }
  }
}
