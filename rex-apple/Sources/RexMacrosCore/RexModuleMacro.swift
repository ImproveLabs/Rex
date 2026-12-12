import ExpoModulesMacrosCore
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@RexModule` in a build with expo-modules-core: Expo's `@ExpoModule` expansion, computed by
/// `ExpoModuleMacro` itself on the class with `@Rex` spelled `@JS`, followed by the Rust half.
public struct RexExpoModuleMacro {}

/// `@RexModule` in a build without expo-modules-core: the Rust half only.
public struct RexModuleMacro {}

// MARK: - Member role

extension RexExpoModuleMacro: MemberMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      throw MacroExpansionErrorMessage("@RexModule can only be applied to a class")
    }
    let rewrite = RexRewrite.module(classDecl, forExpo: true)
    let mapped = RexMappedContext(base: context, rewrites: [rewrite])
    let rewrittenClass = rewrite.rewritten.as(ClassDeclSyntax.self)!
    let expoAttribute = rewrittenClass.attributes.first {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "ExpoModule"
    }!.as(AttributeSyntax.self)!
    var members = try ExpoModuleMacro.expansion(
      of: expoAttribute,
      providingMembersOf: rewrittenClass,
      conformingTo: protocols,
      in: mapped
    )
    members += rexMembers(of: classDecl, node: node, forExpo: true, in: context)
    return members
  }
}

extension RexModuleMacro: MemberMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      throw MacroExpansionErrorMessage("@RexModule can only be applied to a class")
    }
    return rexMembers(of: classDecl, node: node, forExpo: false, in: context)
  }
}

// MARK: - Member attribute role

extension RexExpoModuleMacro: MemberAttributeMacro {
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingAttributesFor member: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [AttributeSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      return []
    }
    let isRexMember = rexAttribute(of: member) != nil
    let classRewrite = RexRewrite.module(classDecl, forExpo: true)
    let memberRewrite = RexRewrite.member(member)
    let mapped = RexMappedContext(base: context, rewrites: [classRewrite, memberRewrite])
    let rewrittenClass = classRewrite.rewritten.as(ClassDeclSyntax.self)!
    let expoAttribute = rewrittenClass.attributes.first {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "ExpoModule"
    }!.as(AttributeSyntax.self)!
    let attributes = try ExpoModuleMacro.expansion(
      of: expoAttribute,
      attachedTo: rewrittenClass,
      providingAttributesFor: memberRewrite.rewritten.as(DeclSyntax.self)!,
      in: mapped
    )
    guard isRexMember else {
      return attributes
    }
    // Rust calls a `@Rex` member from any thread, so it isn't isolated to the JavaScript thread: the
    // binding that Expo generates calls it from there as a nonisolated member.
    return attributes.filter { $0.attributeName.trimmedDescription != "JavaScriptActor" }
  }
}

extension RexModuleMacro: MemberAttributeMacro {
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingAttributesFor member: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [AttributeSyntax] {
    return []
  }
}

// MARK: - Extension role

extension RexExpoModuleMacro: ExtensionMacro {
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
    let rewrite = RexRewrite.module(classDecl, forExpo: true)
    let mapped = RexMappedContext(base: context, rewrites: [rewrite])
    let rewrittenClass = rewrite.rewritten.as(ClassDeclSyntax.self)!
    let expoAttribute = rewrittenClass.attributes.first {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "ExpoModule"
    }!.as(AttributeSyntax.self)!
    let expoProtocols = protocols.filter { $0.trimmedDescription != "RexModule" }
    var extensions = try ExpoModuleMacro.expansion(
      of: expoAttribute,
      attachedTo: rewrittenClass,
      providingExtensionsOf: type,
      conformingTo: expoProtocols,
      in: mapped
    )
    let subclassesModule = inheritedModuleType(of: classDecl) != nil
    if protocols.contains(where: { $0.trimmedDescription == "RexModule" }) {
      extensions.append(rexConformance(for: type, expo: true, subclassesModule: subclassesModule))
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

extension RexModuleMacro: ExtensionMacro {
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    var extensions: [ExtensionDeclSyntax] = []
    if protocols.contains(where: { $0.trimmedDescription == "RexModule" }) {
      extensions.append(rexConformance(for: type, expo: false, subclassesModule: false))
    }
    if protocols.contains(where: { $0.trimmedDescription == "Sendable" }) {
      extensions.append(
        DeclSyntax("extension \(type.trimmed): @unchecked Sendable {}").cast(ExtensionDeclSyntax.self)
      )
    }
    return extensions
  }
}

private func rexConformance(for type: some TypeSyntaxProtocol, expo: Bool, subclassesModule: Bool) -> ExtensionDeclSyntax {
  // A subclass of `Module` is registered as itself, and Expo's registry asks it for the one instance; any other
  // module is registered through the `RexExpoModule` adapter.
  let protocols = !expo ? "RexModule" : subclassesModule ? "RexModule, _SharedInstanceModule" : "RexModule, RexExpoAttachable"
  return DeclSyntax("extension \(type.trimmed): nonisolated \(raw: protocols) {}").cast(ExtensionDeclSyntax.self)
}

// MARK: - Peer role: the C symbol of the vtable

extension RexExpoModuleMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    return vtableSymbol(for: declaration, in: context)
  }
}

extension RexModuleMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    return vtableSymbol(for: declaration, in: context)
  }
}

private func vtableSymbol(for declaration: some DeclSyntaxProtocol, in context: some MacroExpansionContext) -> [DeclSyntax] {
  guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
    return []
  }
  let isTopLevel = !context.lexicalContext.contains { $0.isProtocol((any DeclGroupSyntax).self) }
  guard isTopLevel else {
    context.diagnose(
      Diagnostic(
        node: classDecl.name,
        message: RexDiagnostic(
          "A @RexModule class must be declared at the top level of a file: Rust calls it through a C symbol, which Swift exports only from a global function",
          id: "rexmodule-nested"
        )
      )
    )
    return []
  }
  let className = classDecl.name.trimmedDescription
  return [
    """
    @_cdecl("rex_apple_\(raw: className)_vtable")
    nonisolated public func _rexVTable_\(raw: className)() -> UnsafeRawPointer {
      return \(raw: className)._rexVTable.pointer
    }
    """
  ]
}

// MARK: - The Rust half

struct RexDiagnostic: DiagnosticMessage {
  let message: String
  let diagnosticID: MessageID
  let severity: DiagnosticSeverity

  init(_ message: String, id: String, severity: DiagnosticSeverity = .error) {
    self.message = message
    self.diagnosticID = MessageID(domain: "RexMacros", id: id)
    self.severity = severity
  }
}

struct RexFixIt: FixItMessage {
  let message: String
  let fixItID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.fixItID = MessageID(domain: "RexMacros", id: id)
  }
}

/// Reports the `@Rex` members that Rust can't call.
func diagnose(_ issues: [RexMemberIssue], in context: some MacroExpansionContext) {
  for issue in issues {
    switch issue {
    case .javaScriptOnlyType(let type, let name):
      context.diagnose(Diagnostic(node: type, message: RexDiagnostic("'\(name)' exists only in JavaScript, so Rust can't call a @Rex member that takes or returns it. Mark the member @JS to keep it JavaScript only", id: "rex-javascript-only-type")))
    case .closureType(let type):
      context.diagnose(Diagnostic(node: type, message: RexDiagnostic("A @Rex member takes a closure only as a parameter, not optional and not inside another type: Rust passes one closure for it. Use an @Event, or mark the member @JS", id: "rex-closure-type")))
    case .closureMustThrow(let type):
      context.diagnose(Diagnostic(node: type, message: RexDiagnostic("A closure parameter of a @Rex member that returns a value must be 'throws': when the Rust closure fails, panics or was dropped, the closure has no value to return", id: "rex-closure-requires-throws")))
    case .closureTooWide(let type, let count):
      context.diagnose(Diagnostic(node: type, message: RexDiagnostic("A closure parameter of a @Rex member takes at most \(rexMaxClosureArguments) arguments, as a Rust closure does, and this one takes \(count): pass a @RexRecord that holds them instead", id: "rex-closure-arity")))
    case .generic(let node):
      context.diagnose(Diagnostic(node: node, message: RexDiagnostic("A @Rex member can't be generic", id: "rex-generic")))
    case .staticMember(let node):
      context.diagnose(Diagnostic(node: node, message: RexDiagnostic("A @Rex member must be an instance member", id: "rex-static")))
    case .isolatedToActor(let attribute):
      context.diagnose(Diagnostic(node: attribute, message: RexDiagnostic("A @Rex member can't be isolated to '\(attribute.attributeName.trimmedDescription)': it runs only while JavaScript runs, which Rust can't count on. Use @MainActor (Rust then awaits the member) or no isolation, or mark the member @JS", id: "rex-isolated")))
    case .isolatedProperty(let attribute):
      context.diagnose(Diagnostic(node: attribute, message: RexDiagnostic("A @Rex property can't be isolated to '\(attribute.attributeName.trimmedDescription)': JavaScript reads a module property synchronously on its own thread. Make it an async @MainActor @Rex function, which JavaScript and Rust both await", id: "rex-isolated-property")))
    case .isolatedSync(let attribute):
      context.diagnose(Diagnostic(node: attribute, message: RexDiagnostic("A @Rex function isolated to '\(attribute.attributeName.trimmedDescription)' must be 'async': JavaScript and Rust call it from other threads and await the hop to the actor. A blocking hop would deadlock a caller on the main thread", id: "rex-isolated-sync")))
    case .insideIfConfig(let attribute):
      context.diagnose(Diagnostic(node: attribute, message: RexDiagnostic("A @Rex member can't be declared inside '#if': Rust's API is the same in every build. Only @JS members may be inside '#if canImport(ExpoModulesCore)'", id: "rex-in-if-config")))
    case .setter(let node):
      context.diagnose(Diagnostic(node: node, message: RexDiagnostic("Rust can only read a @Rex property", id: "rex-setter", severity: .warning)))
    case .sharedRefPosition(let type):
      context.diagnose(Diagnostic(node: type, message: RexDiagnostic("A SharedRef crosses to Rust only by itself, optional or not: as a parameter, a result or property (async too), a synchronous closure's parameter or result, or an event's payload. Not inside another type, and not through an async closure, which could leave the reference unread. Mark the member @JS to keep it JavaScript only", id: "rex-shared-ref-position")))
    }
  }
}

/// Adds the Fix-It "Mark it @JS" to the JavaScript-only type diagnostics: a member whose signature
/// names a JavaScript-only type changes its `@Rex` to `@JS`.
func javaScriptOnlyFixIts(for classDecl: ClassDeclSyntax, in context: some MacroExpansionContext) {
  for item in classDecl.memberBlock.members {
    guard let attribute = rexAttribute(of: item.decl) else { continue }
    var reader = RexModelReader()
    let wrapper = DeclSyntax("final class _RexCheck {}").cast(ClassDeclSyntax.self)
      .with(\.memberBlock, MemberBlockSyntax(members: [item]))
    _ = reader.module(wrapper, nameArgument: nil)
    for issue in reader.issues {
      guard case .javaScriptOnlyType(_, let name) = issue else { continue }
      let replacement = attribute.with(\.attributeName, TypeSyntax(IdentifierTypeSyntax(name: .identifier("JS"))))
      context.diagnose(
        Diagnostic(
          node: attribute,
          message: RexDiagnostic(
            "'\(name)' exists only in JavaScript, so Rust can't call this member. Mark it @JS to keep it JavaScript only",
            id: "rex-javascript-only-member"
          ),
          fixIts: [
            FixIt(
              message: RexFixIt("Mark it @JS", id: "rex-use-js"),
              changes: [.replace(oldNode: Syntax(attribute), newNode: Syntax(replacement))]
            )
          ]
        )
      )
    }
  }
}

func rexMembers(
  of classDecl: ClassDeclSyntax,
  node: AttributeSyntax,
  forExpo: Bool,
  in context: some MacroExpansionContext
) -> [DeclSyntax] {
  let subclassesModule = inheritedModuleType(of: classDecl) != nil
  var reader = RexModelReader()
  let model = reader.module(classDecl, nameArgument: stringArgument(of: node))
  // A JavaScript-only type gets its own diagnostic with a Fix-It (below); report the rest. With Expo, Expo's own
  // `@JS` expansion already reports a value-returning closure that doesn't throw.
  diagnose(
    reader.issues.filter {
      switch $0 {
      case .javaScriptOnlyType: return false
      case .closureMustThrow: return !forExpo
      default: return true
      }
    },
    in: context
  )
  javaScriptOnlyFixIts(for: classDecl, in: context)

  let className = classDecl.name.trimmedDescription
  var emitted: [DeclSyntax] = []
  emitted.append("nonisolated public static let _rexName = \(literal: model.name)")
  emitted.append("nonisolated public let _rexEvents = RexEventDispatcher(module: \(literal: model.name))")
  if subclassesModule {
    // A subclass of `Module` keeps `BaseModule`'s `init(appContext:)`, `appContext` and `_eventDispatcher`. Rex creates
    // it with `init(_detached:)`, which it inherits unless it declares a designated initializer of its own.
    if declaresDesignatedInit(classDecl) {
      emitted.append("nonisolated public override init(_detached: Void) { super.init(_detached: ()) }")
    }
    emitted.append("nonisolated public static func _rexCreate() -> any RexModule { \(raw: className)(_detached: ()) }")
    emitted.append("public typealias _RexExpoModule = \(raw: className)")
    // `@Event` sends through `BaseModule`'s dispatcher, which gives each event to Rex too (`_forward`).
    let cases = model.events.map { event -> String in
      if let payload = event.payloadType {
        return "case \(stringLiteral(event.name)): _rexForwardEvent(module._rexEvents, event, payload, as: (\(payload)).self)"
      }
      return "case \(stringLiteral(event.name)): _rexForwardEvent(module._rexEvents, event)"
    }
    let body = cases.isEmpty
      ? "_ = (module, event, payload)"
      : "switch event {\n\(cases.joined(separator: "\n"))\ndefault: break\n}"
    emitted.append(
      """
      nonisolated public func _rexConnect() {
        _rexConnectExpoEvents { module, event, payload in
          \(raw: body)
        }
      }
      """
    )
  } else {
    // `@Event` sends through `self._eventDispatcher`, which reaches Rust and JavaScript here.
    emitted.append("nonisolated public var _eventDispatcher: RexEventDispatcher { _rexEvents }")
    if !declaresInit(classDecl) {
      emitted.append("nonisolated public required init() {}")
    }
    emitted.append("nonisolated public static func _rexCreate() -> any RexModule { \(raw: className)() }")
  }
  if forExpo && !subclassesModule {
    emitted.append(
      """
      nonisolated public func _rexAttach(appContext: AppContext?) {
        self.appContext = appContext
      }
      """
    )
    emitted.append("public typealias _RexExpoModule = RexExpoModule<\(raw: className)>")
  }
  let entries = model.members.map { thunk(for: $0, className: className) }
  let entriesList = entries.isEmpty ? "[]" : "[\n\(entries.joined(separator: ",\n"))\n]"
  emitted.append(
    """
    nonisolated public static let _rexVTable = RexVTable(
      signature: \(literal: model.signature),
      layouts: \(raw: layoutsList(of: model)),
      instance: { _rexInstancePointer(\(raw: className).self) },
      entries: \(raw: entriesList)
    )
    """
  )
  return emitted
}

/// The layouts of the records and enums that the members and events use, which RexCore adds to the signature.
private func layoutsList(of model: RexModuleModel) -> String {
  var types: [String] = []
  for member in model.members {
    // A closure parameter contributes the types of its own parameters and result.
    let parameterTypes = member.parameters.flatMap { parameter in
      parameter.closure.map { $0.parameters + [$0.returnType].compactMap { $0 } } ?? [parameter.type]
    }
    for type in parameterTypes + [member.returnType].compactMap({ $0 }) where !types.contains(type) {
      types.append(type)
    }
  }
  for type in model.events.compactMap(\.payloadType) where !types.contains(type) {
    types.append(type)
  }
  return "[" + types.map { "_rexLayoutOf((\($0)).self)" }.joined(separator: ", ") + "]"
}

/// Whether the class declares a designated initializer, so it doesn't inherit `BaseModule`'s.
private func declaresDesignatedInit(_ classDecl: ClassDeclSyntax) -> Bool {
  classDecl.memberBlock.members.contains { item in
    guard let initDecl = item.decl.as(InitializerDeclSyntax.self) else { return false }
    return !initDecl.modifiers.contains { $0.name.tokenKind == .keyword(.convenience) }
  }
}

private func stringLiteral(_ text: String) -> String {
  StringLiteralExprSyntax(content: text).description
}

private func declaresInit(_ classDecl: ClassDeclSyntax) -> Bool {
  classDecl.memberBlock.members.contains { item in
    guard let initDecl = item.decl.as(InitializerDeclSyntax.self) else { return false }
    return initDecl.signature.parameterClause.parameters.isEmpty
  }
}

/// The types a Rust closure takes and returns as one 64-bit slot (`RexSlot`).
private let slotTypes: Set<String> = ["Bool", "Int32", "Int", "Int64", "Float", "Double", "Swift.Bool", "Swift.Int32",
  "Swift.Int", "Swift.Int64", "Swift.Float", "Swift.Double"]

private func isSlotType(_ type: String) -> Bool {
  slotTypes.contains(String(type.filter { !$0.isWhitespace }))
}

/// The statements that decode argument `index` from `reader` into `a<index>`: the value, or for a closure parameter
/// the Rust closure and the Swift closure that calls it inline on the calling thread.
func decodeStatements(for parameter: RexParameterModel, index: Int) -> (declaration: String, assignment: String) {
  guard let closure = parameter.closure else {
    return ("let a\(index): \(parameter.type)", "a\(index) = \(decodeExpression(parameter.type))")
  }
  let names = closure.parameters.indices.map { "p\($0)" }
  let header = names.isEmpty ? "{ @Sendable in" : "{ @Sendable \(names.joined(separator: ", ")) in"
  let arguments = names.joined(separator: ", ")
  // A sync closure of primitives only calls Rust with its values in 64-bit slots: nothing encoded or allocated.
  let primitive = !closure.isAsync && closure.parameters.allSatisfy(isSlotType)
    && (closure.returnType.map(isSlotType) ?? true)
  let invoke = closure.isAsync
    ? "await f\(index).callAsync(\(arguments))"
    : "f\(index).\(primitive ? "callSlots" : "call")(\(arguments))"
  let call = "try \(invoke)"
  let body: String
  switch (closure.returnType, closure.isThrowing) {
  // A platform object Rust returns is read through its box (`_RexRef`), which adopts it and checks its class.
  case (.some(let type), _) where sharedRefType(of: type) != nil:
    let shared = sharedRefType(of: type)!
    body = "return (\(call) as \(shared.optional ? "_RexOptionalRef" : "_RexRef")<\(shared.element)>).value"
  case (.some, _): body = "return \(call)"
  case (nil, true): body = "let _: RexVoid = \(call)"
  // A closure that can't throw ignores a failure of the Rust closure.
  case (nil, false): body = "let _: RexVoid? = try? \(invoke)"
  }
  return (
    "let a\(index): \(closure.swiftType)",
    "let f\(index) = try RexRustFunction(rexFrom: &reader)\na\(index) = \(header)\n\(body)\n}"
  )
}


/// The `@convention(c)` thunk of a member, as a raw pointer for the vtable.
func thunk(for member: RexMemberModel, className: String) -> String {
  let selfExpression = "_rexSelf(s, as: \(className).self)"
  func makeCall(on receiver: String) -> String {
    switch member.kind {
    case .getter:
      return "\(receiver).\(member.swiftName)"
    case .function:
      let arguments = member.parameters.enumerated().map { index, parameter in
      let label = parameter.label.map { "\($0): " } ?? ""
      return member.abi == .direct ? "\(label)a\(index)" : "\(label)a\(index)"
    }.joined(separator: ", ")
      return "\(receiver).\(member.swiftName)(\(arguments))"
    }
  }
  let mainSync = member.isolation == "MainActor" && !member.isAsync
  // A sync `@MainActor` member runs in place on the main thread and fails elsewhere (`_rexOnMain`). Its captures
  // cross into the main-actor closure in a `_RexUnchecked` box: `_rexOnMain` runs the closure at once, on this thread.
  let captured = (["module"] + member.parameters.indices.map { "a\($0)" }).joined(separator: ", ")
  let call = mainSync
    ? "_rexOnMain(\(stringLiteral(className + "." + member.name))) { let (\(captured)) = _rexCaptured.value; return \(member.isThrowing ? "try " : "")\(makeCall(on: "module")) }"
    : makeCall(on: selfExpression)
  let tryPrefix = member.isThrowing || mainSync ? "try " : ""

  switch member.abi {
  case .direct:
    let parameterTypes = member.parameters.map(\.type)
    let cParameters = (["UnsafeRawPointer"] + parameterTypes).joined(separator: ", ")
    let closureParameters = (["s"] + member.parameters.indices.map { "a\($0)" }).joined(separator: ", ")
    let returnType = member.returnType ?? "Void"
    return """
      unsafeBitCast(
        { (\(closureParameters)) in \(call) } as @convention(c) (\(cParameters)) -> \(returnType),
        to: UnsafeRawPointer.self
      )
      """
  case .buffer:
    let decodes = member.parameters.enumerated().map { index, parameter in
      guard parameter.closure != nil else { return "let a\(index): \(parameter.type) = \(decodeExpression(parameter.type))" }
      let statements = decodeStatements(for: parameter, index: index)
      return "\(statements.declaration)\n\(statements.assignment)"
    } + (mainSync ? ["let _rexCaptured = _RexUnchecked((\(([selfExpression] + member.parameters.indices.map { "a\($0)" }).joined(separator: ", "))))"] : [])
    let body: String
    if member.returnType == nil {
      body = (decodes + ["\(tryPrefix)\(call)", "return RexVoid()"]).joined(separator: "\n")
    } else {
      body = (decodes + ["return \(tryPrefix)\(call)"]).joined(separator: "\n")
    }
    return """
      unsafeBitCast(
        { (s, args, count, out) in
          _rexCall(out) {
            var reader = RexReader(args, count)
            \(body)
          }
        } as @convention(c) (UnsafeRawPointer, UnsafeRawPointer?, Int, UnsafeMutablePointer<rex_buf>) -> Int32,
        to: UnsafeRawPointer.self
      )
      """
  case .async:
    let decodes = member.parameters.enumerated().map { index, parameter in
      decodeStatements(for: parameter, index: index).declaration
    }
    let moduleCall = makeCall(on: "module")
    // A member isolated to a global actor (`@MainActor`) is awaited from the task, which hops to the actor.
    // A platform object leaves the task in a `_RexUnchecked` box too; Rust adopts the retain it gives on completion.
    let boxesResult = member.returnType.map { sharedRefType(of: $0) != nil } ?? false
    let result = member.returnType == nil
      ? "\(tryPrefix)await \(moduleCall)\nreturn RexVoid()"
      : boxesResult
        ? "return _RexUnchecked(\(tryPrefix)await \(moduleCall))"
        : "return \(tryPrefix)await \(moduleCall)"
    let declarations = member.parameters.enumerated().map { index, parameter in decodeStatements(for: parameter, index: index).declaration }
    let assignments = member.parameters.enumerated().map { index, parameter in decodeStatements(for: parameter, index: index).assignment }
    // A platform object crosses into the task in a `_RexUnchecked` box: Expo's `SharedRef` isn't `Sendable`, and the
    // task is the only holder of this reference.
    let boxed = member.parameters.indices.filter { sharedRefType(of: member.parameters[$0].type) != nil }
    let boxes = boxed.map { "let a\($0)Box = _RexUnchecked(a\($0))" }
    let unboxes = boxed.map { "let a\($0) = a\($0)Box.value" }
    let decodeBlock = decodes.isEmpty
      ? ""
      : """
        \(declarations.joined(separator: "\n"))
        do {
          var reader = RexReader(args, count)
          \(assignments.joined(separator: "\n"))
        } catch {
          return _rexFailDecoding(error, context: context, complete: complete)
        }\(boxes.map { "\n\($0)" }.joined())
        """
    return """
      unsafeBitCast(
        { (s, args, count, context, complete) in
          let module = \(selfExpression)
          \(decodeBlock)
          return \(member.isolation == "MainActor" ? "_rexStartAsyncOnMain" : "_rexStartAsync")(context: context, complete: complete) {\(member.isolation == "MainActor" ? " @MainActor in" : "")
            \((unboxes + [result]).joined(separator: "\n"))
          }
        } as @convention(c) (UnsafeRawPointer, UnsafeRawPointer?, Int, UnsafeMutableRawPointer?, rex_complete_fn) -> UnsafeMutableRawPointer?,
        to: UnsafeRawPointer.self
      )
      """
  }
}

// MARK: - Module subclasses

/// The inherited `Module` (`BaseModule`) type of a class, if any.
func inheritedModuleType(of classDecl: ClassDeclSyntax) -> InheritedTypeSyntax? {
  classDecl.inheritanceClause?.inheritedTypes.first {
    ["Module", "BaseModule", "ExpoModulesCore.Module", "ExpoModulesCore.BaseModule"].contains($0.type.trimmedDescription)
  }
}
