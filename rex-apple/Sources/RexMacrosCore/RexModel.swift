import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder

// The Rust-facing description of a module, record or enum, read from the syntax tree. The macro
// builds the vtable from it and the scanner (`rex-apple-scan`) writes it as the manifest that the
// Rust code generator reads, so the two always agree on the order and shape of the entries. The
// signature string goes into the vtable too, and Rust compares it with its own at registration.

public struct RexManifest: Codable, Sendable {
  public var schemaVersion = 1
  public var modules: [RexModuleModel] = []
  public var records: [RexRecordModel] = []
  public var enums: [RexEnumModel] = []
  public var unions: [RexUnionModel] = []

  public init() {}
}

public struct RexModuleModel: Codable, Sendable {
  /// The Swift class name, which names the vtable symbol: `rex_apple_<className>_vtable`.
  public var className: String
  /// The module name (`@RexModule("Name")`, else the class name), as in JavaScript.
  public var name: String
  public var members: [RexMemberModel]
  public var events: [RexEventModel]
  /// The Spec protocol (`<Module>Spec`).
  public var spec: String
  public var signature: String
  /// `rustOnlyModule: true`: JavaScript never sees the module.
  public var rustOnly: Bool
}

public enum RexABI: String, Codable, Sendable {
  /// Scalars in and out as C values; synchronous, doesn't throw.
  case direct
  /// Arguments and result in encoded buffers; synchronous; may throw.
  case buffer
  /// Like `buffer`, but runs in a task and completes through a callback.
  case async
}

public struct RexParameterModel: Codable, Sendable {
  public var label: String?
  public var name: String
  /// The type as written, or for a closure its normalized spelling (`(String,Int) async throws->String`), which the
  /// signature uses so attributes such as `@escaping` and `@Sendable` don't count.
  public var type: String
  /// A closure parameter: Rust passes a closure that Swift calls (`Callback` or `AsyncCallback` in Rust).
  public var closure: RexClosureModel? = nil
}

/// The type of a closure parameter of a `@Rex` member.
public struct RexClosureModel: Codable, Sendable {
  public var parameters: [String]
  /// `nil` for a closure that returns nothing.
  public var returnType: String?
  public var isAsync: Bool
  public var isThrowing: Bool

  /// The signature spelling: `(A,B) async throws->R`.
  public var normalized: String {
    "(" + parameters.joined(separator: ",") + ")" + (isAsync ? " async" : "") + (isThrowing ? " throws" : "") + "->"
      + (returnType ?? "()")
  }

  /// The Swift type of the wrapper that the thunk passes for it.
  public var swiftType: String {
    "@Sendable (" + parameters.joined(separator: ", ") + ")" + (isAsync ? " async" : "") + (isThrowing ? " throws" : "")
      + " -> " + (returnType ?? "Void")
  }
}

public struct RexMemberModel: Codable, Sendable {
  public enum Kind: String, Codable, Sendable {
    case function
    case getter
    /// A settable property's setter: one parameter, the new value. Its vtable name is `set:<name>`.
    case setter
  }

  public var kind: Kind
  public var swiftName: String
  public var name: String
  public var parameters: [RexParameterModel]
  /// `nil` for a function that returns nothing.
  public var returnType: String?
  public var isAsync: Bool
  public var isThrowing: Bool
  public var abi: RexABI
  public var index: Int
  /// The global actor the member is isolated to (`MainActor`), if any. An async one starts on the actor; a sync one
  /// must be `@MainActor`, and runs in place on the main thread or fails (DESIGN.md, "Apple: main-actor members").
  public var isolation: String? = nil
  /// The fingerprint the Spec pins (REX.md, section 10.3).
  public var fingerprint: UInt64 = 0
  /// Named in `rustOnly`: JavaScript's bindings leave it out.
  public var rustOnly: Bool = false

  /// The name in the vtable: the requirement's, or `set:<name>` for a setter.
  public var vtableName: String { kind == .setter ? "set:" + name : name }

  /// `rex_member.abi`: the convention, with 0x100 for a member isolated to the main actor.
  public var abiFlags: Int {
    let base: Int
    switch abi {
    case .direct: base = 0
    case .buffer: base = 1
    case .async: base = 2
    }
    return base | (isolation == "MainActor" ? 0x100 : 0)
  }
}

public struct RexEventModel: Codable, Sendable {
  public var property: String
  public var name: String
  /// `nil` for an event without a payload.
  public var payloadType: String?
  public var fingerprint: UInt64 = 0
  /// Named in `observed`: the Spec has `<name>Observed()` and `<name>Unobserved()`.
  public var observed: Bool = false
  /// Named in `rustOnly`: JavaScript doesn't hear it.
  public var rustOnly: Bool = false
}

public struct RexRecordModel: Codable, Sendable {
  public struct Field: Codable, Sendable {
    public var name: String
    public var type: String
    public var hasDefault: Bool

    public init(name: String, type: String, hasDefault: Bool) {
      self.name = name
      self.type = type
      self.hasDefault = hasDefault
    }
  }

  public var name: String
  public var fields: [Field]

  public init(name: String, fields: [Field]) {
    self.name = name
    self.fields = fields
  }
}

public struct RexEnumModel: Codable, Sendable {
  public var name: String
  public var rawType: String
  public var cases: [String]
  public var rawValues: [String]
}

/// A `@RexUnion` enum: a Swift enum whose cases may carry values, crossing as Android's `@Union` does (an Int32 case
/// index, then the case's values).
public struct RexUnionModel: Codable, Sendable {
  public struct Value: Codable, Sendable {
    public var label: String?
    public var type: String

    public init(label: String?, type: String) {
      self.label = label
      self.type = type
    }
  }

  public struct Case: Codable, Sendable {
    public var name: String
    /// None for a tag, one for a case that carries a value, two or more (all labeled) for a case that carries a
    /// record's worth of fields.
    public var values: [Value]

    public init(name: String, values: [Value]) {
      self.name = name
      self.values = values
    }

    /// The record a case with two or more values carries, named after the case (`segment` -> `Segment`), as Android
    /// names the record of a `data class` variant after the class.
    public var recordName: String? {
      values.count > 1 ? name.prefix(1).uppercased() + name.dropFirst() : nil
    }
  }

  public var name: String
  public var cases: [Case]

  public init(name: String, cases: [Case]) {
    self.name = name
    self.cases = cases
  }
}

// MARK: - Reading the model

/// The scalar types that the direct ABI passes as C values.
let directScalarTypes: Set<String> = [
  "Bool", "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64", "Double", "Float",
]

/// Types that have no meaning outside JavaScript: a `@Rex` member that names one is an error, with a
/// Fix-It to `@JS`.
public let javaScriptOnlyTypeNames: Set<String> = [
  "JavaScriptValue", "JavaScriptObject", "JavaScriptFunction", "JavaScriptArray", "JavaScriptRuntime",
  "JavaScriptTypedArray", "JavaScriptArrayBuffer", "JavaScriptBigInt", "JavaScriptSymbol", "JavaScriptWeakObject",
  "JavaScriptBorrowedValue", "JavaScriptValuesBuffer", "JavaScriptCallback", "JavaScriptPromise", "JSValue",
  "AppContext", "Promise", "Either", "TypedArray", "ArrayBuffer", "NativeArrayBuffer", "JavaScriptRef",
  "UIView", "View", "AnyNativeView",
]

/// The most arguments a closure parameter of a `@Rex` member takes: what a Rust closure takes (`rex::MAX_CLOSURE_ARGUMENTS`),
/// as many as a Kotlin lambda parameter may declare.
public let rexMaxClosureArguments = 8

public enum RexMemberIssue {
  case javaScriptOnlyType(TypeSyntax, String)
  case closureType(TypeSyntax)
  case closureMustThrow(TypeSyntax)
  case closureTooWide(TypeSyntax, Int)
  case isolatedProperty(AttributeSyntax)
  case isolatedSync(AttributeSyntax)
  case generic(Syntax)
  case staticMember(Syntax)
  case isolatedToActor(AttributeSyntax)
  /// An event requirement with more than one parameter.
  case eventShape(Syntax, String)
  /// A member or event the attribute pins no fingerprint for.
  case fingerprint(Syntax, String)
  /// A `SharedRef` where it can't cross: anywhere but at the top of a parameter, a synchronous result or property, a
  /// synchronous closure's parameter or result, or an event's payload.
  case sharedRefPosition(TypeSyntax)
}

public struct RexModelReader {
  public var issues: [RexMemberIssue] = []

  public init() {}

  /// Reads a Spec: the requirements of a protocol attached to `@RexSpec` (REX.md, Appendix A). Members are in
  /// requirement order; the requirements named in `events`, and the listener hooks of the `observed` ones, are events.
  public mutating func spec(_ protocolDecl: ProtocolDeclSyntax, arguments: RexSpecArguments) -> RexModuleModel {
    var members: [RexMemberModel] = []
    var events: [RexEventModel] = []
    let hooks = Set(arguments.observed.flatMap { [$0 + "Observed", $0 + "Unobserved"] })
    for item in protocolDecl.memberBlock.members {
      let decl = item.decl
      if let funcDecl = decl.as(FunctionDeclSyntax.self), arguments.events.contains(funcDecl.name.text) {
        let name = funcDecl.name.text
        let parameters = funcDecl.signature.parameterClause.parameters
        if parameters.count > 1 {
          issues.append(.eventShape(Syntax(funcDecl), name))
          continue
        }
        let payload = parameters.first?.type
        if let payload, !checkSharedRefs(payload, allowed: true) || !checkTypes([payload]) {
          continue
        }
        events.append(
          RexEventModel(
            property: name,
            name: name,
            payloadType: payload?.trimmedDescription,
            fingerprint: fingerprint(arguments, name, at: funcDecl.name),
            observed: arguments.observed.contains(name),
            rustOnly: arguments.rustOnly.contains(name)
          )
        )
        continue
      }
      if let funcDecl = decl.as(FunctionDeclSyntax.self), hooks.contains(funcDecl.name.text) {
        continue
      }
      for var member in readMember(decl) {
        member.index = members.count
        member.fingerprint = fingerprint(arguments, member.vtableName, at: memberNameToken(decl) ?? TokenSyntax.identifier(member.name))
        member.rustOnly = arguments.rustOnly.contains(member.name)
        members.append(member)
      }
    }
    var model = RexModuleModel(
      className: arguments.implementation,
      name: arguments.name,
      members: members,
      events: events,
      spec: protocolDecl.name.text,
      signature: "",
      rustOnly: arguments.rustOnlyModule
    )
    model.signature = signature(of: model)
    return model
  }

  private mutating func fingerprint(_ arguments: RexSpecArguments, _ key: String, at node: TokenSyntax) -> UInt64 {
    guard let text = arguments.fingerprints[key], text.count == 16, let value = UInt64(text, radix: 16) else {
      issues.append(.fingerprint(Syntax(node), key))
      return 0
    }
    return value
  }

  /// The members of one requirement: a function, or a property's getter (and setter when it has one).
  mutating func readMember(_ decl: DeclSyntax) -> [RexMemberModel] {
    if let modifiers = decl.asProtocol(WithModifiersSyntax.self)?.modifiers,
      modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class) })
    {
      issues.append(.staticMember(Syntax(decl)))
      return []
    }
    var isolation: String?
    if let actor = globalActorAttribute(of: decl) {
      // A global actor other than the JavaScript thread's: Rust awaits the member, which hops to the actor.
      let name = actor.attributeName.trimmedDescription
      if name.hasSuffix("JavaScriptActor") {
        issues.append(.isolatedToActor(actor))
        return []
      }
      isolation = name
    }
    if let funcDecl = decl.as(FunctionDeclSyntax.self) {
      if funcDecl.genericParameterClause != nil || funcDecl.genericWhereClause != nil {
        issues.append(.generic(Syntax(funcDecl)))
        return []
      }
      var parameters: [RexParameterModel] = []
      var types: [TypeSyntax] = []
      for parameter in funcDecl.signature.parameterClause.parameters {
        var model = RexParameterModel(
          label: parameter.firstName.tokenKind == .wildcard ? nil : parameter.firstName.text,
          name: (parameter.secondName ?? parameter.firstName).text,
          type: parameter.type.trimmedDescription
        )
        if let closure = closureParameterType(parameter.type) {
          // A closure parameter: Rust passes a closure. Its own parameters and result cross like any value.
          // Rust's closures take at most `rexMaxClosureArguments` (its `Args` tuples, as a Kotlin lambda).
          if closure.parameters.count > rexMaxClosureArguments {
            issues.append(.closureTooWide(parameter.type, closure.parameters.count))
            return []
          }
          var closureTypes = closure.parameters.map(\.type)
          closureTypes.append(closure.returnClause.type)
          // A platform object crosses a sync closure only: an async one could leave a written reference unread.
          let closureIsAsync = closure.effectSpecifiers?.asyncSpecifier != nil
          guard checkTypes(closureTypes), closureTypes.allSatisfy({ checkSharedRefs($0, allowed: !closureIsAsync) }) else {
            return []
          }
          let returnName = closure.returnClause.type.trimmedDescription
          let closureModel = RexClosureModel(
            parameters: closure.parameters.map { $0.type.trimmedDescription },
            returnType: returnName == "Void" || returnName == "()" ? nil : returnName,
            isAsync: closureIsAsync,
            isThrowing: closure.effectSpecifiers?.throwsClause != nil
          )
          if closureModel.returnType != nil && !closureModel.isThrowing {
            issues.append(.closureMustThrow(parameter.type))
            return []
          }
          model.type = closureModel.normalized
          model.closure = closureModel
        } else {
          types.append(parameter.type)
        }
        parameters.append(model)
      }
      guard types.allSatisfy({ checkSharedRefs($0, allowed: true) }) else { return [] }
      let returnType = funcDecl.signature.returnClause.map(\.type)
      if let returnType { types.append(returnType) }
      guard checkTypes(types) else { return [] }
      let effects = funcDecl.signature.effectSpecifiers
      let isAsync = effects?.asyncSpecifier != nil
      // A platform object may be any member's result, async ones included: Rust adopts the retain Swift gives when the
      // call completes, whether or not anybody awaits it.
      if let returnType, !checkSharedRefs(returnType, allowed: true) { return [] }
      // A sync member of another global actor would need a blocking hop. A sync `@MainActor` one runs in place
      // when its caller is on the main thread (Bun and Node, or Rust there), and fails naming itself otherwise;
      // Rust's generated API offers its async form first (DESIGN.md, "Main actor").
      if let isolation, isolation != "MainActor", !isAsync, let actor = globalActorAttribute(of: decl) {
        issues.append(.isolatedSync(actor))
        return []
      }
      let returnName = returnType.map { $0.trimmedDescription }.flatMap { $0 == "Void" || $0 == "()" ? nil : $0 }
      return [
        RexMemberModel(
          kind: .function,
          swiftName: funcDecl.name.text,
          name: funcDecl.name.text,
          parameters: parameters,
          returnType: returnName,
          isAsync: isAsync,
          isThrowing: effects?.throwsClause != nil,
          abi: abi(parameters: parameters.map(\.type), returnType: returnName, isAsync: isAsync, isolation: isolation),
          index: 0,
          isolation: isolation
        )
      ]
    }
    guard let varDecl = decl.as(VariableDeclSyntax.self) else { return [] }
    // Expo binds a module property synchronously on the JavaScript thread, so an isolated property can't be bound.
    if isolation != nil, let actor = globalActorAttribute(of: decl) {
      issues.append(.isolatedProperty(actor))
      return []
    }
    var members: [RexMemberModel] = []
    for binding in varDecl.bindings {
      guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self), let type = binding.typeAnnotation?.type else {
        continue
      }
      guard checkTypes([type]), checkSharedRefs(type, allowed: true) else { continue }
      let effects = getterEffects(binding)
      let name = identifier.identifier.text
      let typeName = type.trimmedDescription
      members.append(
        RexMemberModel(
          kind: .getter,
          swiftName: name,
          name: name,
          parameters: [],
          returnType: typeName,
          isAsync: effects.isAsync,
          isThrowing: effects.isThrowing,
          abi: abi(parameters: [], returnType: typeName, isAsync: effects.isAsync, isolation: nil),
          index: 0
        )
      )
      if hasSetter(binding) {
        members.append(
          RexMemberModel(
            kind: .setter,
            swiftName: name,
            name: name,
            parameters: [RexParameterModel(label: nil, name: "newValue", type: typeName)],
            returnType: nil,
            isAsync: false,
            isThrowing: false,
            abi: abi(parameters: [typeName], returnType: nil, isAsync: false, isolation: nil),
            index: 0
          )
        )
      }
    }
    return members
  }

  mutating func checkTypes(_ types: [TypeSyntax]) -> Bool {
    for type in types {
      if let (node, name) = firstJavaScriptOnlyType(in: type) {
        issues.append(.javaScriptOnlyType(node, name))
        return false
      }
      if containsClosure(type) {
        issues.append(.closureType(type))
        return false
      }
    }
    return true
  }

  /// Whether the `SharedRef`s in `type` may cross: only one at its top (`SharedRef<T>` or `SharedRef<T>?`), and only
  /// where `allowed`. Reports the first that may not.
  mutating func checkSharedRefs(_ type: TypeSyntax, allowed: Bool) -> Bool {
    guard let found = firstSharedRef(in: type) else { return true }
    if allowed, let top = sharedRefType(type), firstSharedRef(in: top.element) == nil {
      return true
    }
    issues.append(.sharedRefPosition(found))
    return false
  }
}

// MARK: - Platform objects

/// The class of a `SharedRef<T>` or `SharedRef<T>?` (also `Optional<SharedRef<T>>`, a module-qualified `SharedRef`),
/// and whether it is optional; `nil` for any other type.
public func sharedRefType(_ type: TypeSyntax) -> (element: TypeSyntax, optional: Bool)? {
  var type = type
  var optional = false
  if let wrapped = type.as(OptionalTypeSyntax.self) {
    type = wrapped.wrappedType
    optional = true
  } else if let wrapped = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
    type = wrapped.wrappedType
    optional = true
  } else if let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.text == "Optional",
    let argument = identifier.genericArgumentClause?.arguments.first, identifier.genericArgumentClause?.arguments.count == 1,
    case .type(let wrapped) = argument.argument
  {
    type = wrapped
    optional = true
  }
  let arguments: GenericArgumentClauseSyntax?
  if let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.text == "SharedRef" {
    arguments = identifier.genericArgumentClause
  } else if let member = type.as(MemberTypeSyntax.self), member.name.text == "SharedRef" {
    arguments = member.genericArgumentClause
  } else {
    return nil
  }
  guard let arguments, arguments.arguments.count == 1, case .type(let element) = arguments.arguments.first!.argument else {
    return nil
  }
  return (element, optional)
}

/// `sharedRefType` of a type as written: the class's spelling, and whether it is optional.
public func sharedRefType(of text: String) -> (element: String, optional: Bool)? {
  sharedRefType(TypeSyntax(stringLiteral: text)).map { ($0.element.trimmedDescription, $0.optional) }
}

func firstSharedRef(in type: TypeSyntax) -> TypeSyntax? {
  final class Finder: SyntaxVisitor {
    var found: TypeSyntax?
    override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
      if found == nil, node.name.text == "SharedRef" { found = TypeSyntax(node) }
      return .visitChildren
    }
    override func visit(_ node: MemberTypeSyntax) -> SyntaxVisitorContinueKind {
      if found == nil, node.name.text == "SharedRef" { found = TypeSyntax(node) }
      return .visitChildren
    }
  }
  let finder = Finder(viewMode: .sourceAccurate)
  finder.walk(type)
  return finder.found
}

/// The expression that decodes a value of `type` (as written) from `reader`: `_rexDecode`, or for a platform object
/// the box that reads one (`_RexRef`, `_RexOptionalRef`).
func decodeExpression(_ type: String) -> String {
  guard let shared = sharedRefType(of: type) else { return "try _rexDecode(&reader)" }
  return "(try _rexDecode(&reader) as \(shared.optional ? "_RexOptionalRef" : "_RexRef")<\(shared.element)>).value"
}

/// The calling convention of a member (REX.md, section 10.2, and Appendix B): `async` for an async member, `direct` when
/// every parameter and the result are scalars, else `buffer`. A sync `@MainActor` member takes the buffer convention,
/// since Rust calls it as async too.
func abi(parameters: [String], returnType: String?, isAsync: Bool, isolation: String?) -> RexABI {
  if isAsync {
    return .async
  }
  if isolation == nil && parameters.allSatisfy(directScalarTypes.contains)
    && (returnType == nil || directScalarTypes.contains(returnType!))
  {
    return .direct
  }
  return .buffer
}

/// The layout of a record, as its `_rexLayout` reports it: `record Name{field:Type,...}`.
public func layout(of record: RexRecordModel) -> String {
  "record \(record.name){" + record.fields.map { "\($0.name):\($0.type)" }.joined(separator: ",") + "}"
}

/// The layout of an enum, as `RexEnum._rexLayout` reports it: `enum Name:Raw{raw|...}`.
public func layout(of enumModel: RexEnumModel) -> String {
  "enum \(enumModel.name):\(enumModel.rawType){" + enumModel.rawValues.joined(separator: "|") + "}"
}

/// The layout of a union, as its `_rexLayout` reports it: `union Name{tag|case:Type|case(label:Type,...)}`. A case's
/// one value is unlabeled in the layout (its label doesn't cross); the values of a record case keep their labels.
public func layout(of union: RexUnionModel) -> String {
  "union \(union.name){" + union.cases.map(caseLayout).joined(separator: "|") + "}"
}

func caseLayout(_ unionCase: RexUnionModel.Case) -> String {
  switch unionCase.values.count {
  case 0: return unionCase.name
  case 1: return "\(unionCase.name):\(unionCase.values[0].type)"
  default:
    return unionCase.name + "(" + unionCase.values.map { "\($0.label ?? "_"):\($0.type)" }.joined(separator: ",") + ")"
  }
}

/// The full signature of a module, as its vtable reports it: the members and events (`signature(of:)`), then the
/// layout of each record and enum of the manifest that they use, directly or inside another, sorted.
public func fullSignature(
  of module: RexModuleModel,
  records: [RexRecordModel],
  enums: [RexEnumModel],
  unions: [RexUnionModel] = []
) -> String {
  var layouts: Set<String> = []
  var visited: Set<String> = []
  func visit(_ type: String) {
    for name in identifiers(in: type) where visited.insert(name).inserted {
      if let record = records.first(where: { $0.name == name }) {
        layouts.insert(layout(of: record))
        record.fields.forEach { visit($0.type) }
      } else if let enumModel = enums.first(where: { $0.name == name }) {
        layouts.insert(layout(of: enumModel))
      } else if let union = unions.first(where: { $0.name == name }) {
        layouts.insert(layout(of: union))
        union.cases.flatMap(\.values).forEach { visit($0.type) }
      }
    }
  }
  for member in module.members {
    member.parameters.forEach { visit($0.type) }
    member.returnType.map(visit)
  }
  module.events.compactMap(\.payloadType).forEach(visit)
  return ([signature(of: module)] + layouts.sorted().map { "layout \($0)" }).joined(separator: ";")
}

private func identifiers(in type: String) -> [String] {
  var names: [String] = []
  var current = ""
  for character in type {
    if character.isLetter || character.isNumber || character == "_" {
      current.append(character)
    } else if !current.isEmpty {
      names.append(current)
      current = ""
    }
  }
  if !current.isEmpty { names.append(current) }
  return names
}

/// The signature string of a module, the same on both sides of the boundary.
public func signature(of module: RexModuleModel) -> String {
  var parts = ["rex1", module.name]
  for member in module.members {
    let parameters = member.parameters.map { "\($0.label ?? "_"):\($0.type)" }.joined(separator: ",")
    let effects = (member.isAsync ? " async" : "") + (member.isThrowing ? " throws" : "")
    let kind = (member.isolation.map { "@\($0) " } ?? "") + (member.kind == .getter ? "get " : member.kind == .setter ? "set " : "")
    parts.append("\(kind)\(member.name)(\(parameters))\(effects)->\(member.returnType ?? "()")[\(member.abi.rawValue)]")
  }
  for event in module.events {
    parts.append("event \(event.name)(\(event.payloadType ?? ""))")
  }
  return parts.joined(separator: ";")
}

func rexAttribute(of decl: some SyntaxProtocol) -> AttributeSyntax? {
  attribute(named: "Rex", of: decl)
}

func jsAttribute(of decl: some SyntaxProtocol) -> AttributeSyntax? {
  attribute(named: "JS", of: decl)
}

func attribute(named name: String, of decl: some SyntaxProtocol) -> AttributeSyntax? {
  guard let attributes = Syntax(decl).asProtocol(WithAttributesSyntax.self)?.attributes else {
    return nil
  }
  for element in attributes {
    if let attribute = element.as(AttributeSyntax.self), attribute.attributeName.trimmedDescription == name {
      return attribute
    }
  }
  return nil
}

func memberName(_ decl: DeclSyntax) -> String? {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    return funcDecl.name.text
  }
  if let varDecl = decl.as(VariableDeclSyntax.self) {
    return varDecl.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
  }
  if decl.is(InitializerDeclSyntax.self) {
    return "init"
  }
  return nil
}

func stringArgument(of attribute: AttributeSyntax) -> String? {
  guard case .argumentList(let arguments) = attribute.arguments,
    let first = arguments.first, first.label == nil,
    let literal = first.expression.as(StringLiteralExprSyntax.self),
    let segment = literal.segments.first?.as(StringSegmentSyntax.self)
  else {
    return nil
  }
  return segment.content.text
}

func globalActorAttribute(of decl: DeclSyntax) -> AttributeSyntax? {
  guard let attributes = decl.asProtocol(WithAttributesSyntax.self)?.attributes else { return nil }
  for element in attributes {
    guard let attribute = element.as(AttributeSyntax.self) else { continue }
    let name = attribute.attributeName.trimmedDescription
    if name == "MainActor" || name.hasSuffix("JavaScriptActor") || name.hasSuffix("Actor") && name != "Rex" {
      return attribute
    }
  }
  return nil
}

func getterEffects(_ binding: PatternBindingSyntax) -> (isAsync: Bool, isThrowing: Bool) {
  guard let accessors = binding.accessorBlock?.accessors, case .accessors(let list) = accessors else {
    return (false, false)
  }
  for accessor in list where accessor.accessorSpecifier.tokenKind == .keyword(.get) {
    return (accessor.effectSpecifiers?.asyncSpecifier != nil, accessor.effectSpecifiers?.throwsClause != nil)
  }
  return (false, false)
}

func firstJavaScriptOnlyType(in type: TypeSyntax) -> (TypeSyntax, String)? {
  final class Finder: SyntaxVisitor {
    var found: (TypeSyntax, String)?
    override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
      if found == nil, javaScriptOnlyTypeNames.contains(node.name.text) {
        found = (TypeSyntax(node), node.name.text)
      }
      return .visitChildren
    }
    override func visit(_ node: MemberTypeSyntax) -> SyntaxVisitorContinueKind {
      if found == nil, javaScriptOnlyTypeNames.contains(node.name.text) {
        found = (TypeSyntax(node), node.name.text)
      }
      return .visitChildren
    }
  }
  let finder = Finder(viewMode: .sourceAccurate)
  finder.walk(type)
  return finder.found
}

/// The function type of a closure parameter, under `@escaping`, `@Sendable` and parentheses. An optional closure, or a
/// closure nested in another type, is not one (`containsClosure` reports it).
func closureParameterType(_ type: TypeSyntax) -> FunctionTypeSyntax? {
  var type = type
  while true {
    if let attributed = type.as(AttributedTypeSyntax.self) {
      type = attributed.baseType
    } else if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
      only.firstName == nil
    {
      type = only.type
    } else {
      break
    }
  }
  guard let function = type.as(FunctionTypeSyntax.self) else { return nil }
  // A closure that takes or returns a closure has no Rust form.
  if function.parameters.contains(where: { containsClosure($0.type) }) || containsClosure(function.returnClause.type) {
    return nil
  }
  return function
}

func containsClosure(_ type: TypeSyntax) -> Bool {
  final class Finder: SyntaxVisitor {
    var found = false
    override func visit(_ node: FunctionTypeSyntax) -> SyntaxVisitorContinueKind {
      found = true
      return .skipChildren
    }
  }
  let finder = Finder(viewMode: .sourceAccurate)
  finder.walk(type)
  return finder.found
}

/// The event of an `@Event` property, named as Expo names it (the `on` prefix stripped).
func eventModel(_ varDecl: VariableDeclSyntax) -> RexEventModel? {
  guard let attribute = attribute(named: "Event", of: varDecl),
    let binding = varDecl.bindings.first,
    let identifier = binding.pattern.as(IdentifierPatternSyntax.self)
  else {
    return nil
  }
  let payload = eventPayloadType(varDecl)?.trimmedDescription
  let property = identifier.identifier.text
  return RexEventModel(
    property: property,
    name: stringArgument(of: attribute) ?? defaultEventName(for: property),
    payloadType: payload
  )
}

/// The payload type of an `@Event` property (`(Payload) -> Void`), if it has one.
func eventPayloadType(_ varDecl: VariableDeclSyntax) -> TypeSyntax? {
  guard let binding = varDecl.bindings.first else { return nil }
  var functionType = binding.typeAnnotation?.type.as(FunctionTypeSyntax.self)
  if functionType == nil, let attributed = binding.typeAnnotation?.type.as(AttributedTypeSyntax.self) {
    functionType = attributed.baseType.as(FunctionTypeSyntax.self)
  }
  return functionType?.parameters.first.map { parameter -> TypeSyntax in
    if let attributed = parameter.type.as(AttributedTypeSyntax.self) {
      return attributed.baseType
    }
    return parameter.type
  }
}

/// Expo's default event name (`EventMacro.swift`, `defaultEventName(for:)`): `onStatusChange` →
/// `statusChange`, `onURLChange` → `urlChange`, any other name as written.
func defaultEventName(for swiftName: String) -> String {
  guard swiftName.hasPrefix("on") else {
    return swiftName
  }
  let rest = String(swiftName.dropFirst(2))
  guard let first = rest.first, first.isUppercase else {
    return swiftName
  }
  let runEnd = rest.firstIndex { !$0.isUppercase } ?? rest.endIndex
  if rest[..<runEnd].count > 1 && runEnd != rest.endIndex {
    let lastCapital = rest.index(before: runEnd)
    return rest[..<lastCapital].lowercased() + rest[lastCapital...]
  }
  return rest[..<runEnd].lowercased() + rest[runEnd...]
}

// MARK: - Records and enums

public func recordModel(_ structDecl: StructDeclSyntax) -> RexRecordModel {
  var fields: [RexRecordModel.Field] = []
  for item in structDecl.memberBlock.members {
    guard let varDecl = item.decl.as(VariableDeclSyntax.self),
      !varDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.lazy) })
    else {
      continue
    }
    for binding in varDecl.bindings where binding.accessorBlock == nil {
      guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self), let type = binding.typeAnnotation?.type else {
        continue
      }
      fields.append(
        RexRecordModel.Field(
          name: identifier.identifier.text,
          type: type.trimmedDescription,
          hasDefault: binding.initializer != nil
        )
      )
    }
  }
  return RexRecordModel(name: structDecl.name.text, fields: fields)
}

public func enumModel(_ enumDecl: EnumDeclSyntax) -> RexEnumModel? {
  guard let inherited = enumDecl.inheritanceClause?.inheritedTypes.map({ $0.type.trimmedDescription }),
    inherited.contains("RexEnum"), let rawType = inherited.first
  else {
    return nil
  }
  var cases: [String] = []
  var rawValues: [String] = []
  for item in enumDecl.memberBlock.members {
    guard let caseDecl = item.decl.as(EnumCaseDeclSyntax.self) else { continue }
    for element in caseDecl.elements {
      cases.append(element.name.text)
      if let literal = element.rawValue?.value.as(StringLiteralExprSyntax.self),
        let segment = literal.segments.first?.as(StringSegmentSyntax.self)
      {
        rawValues.append(segment.content.text)
      } else {
        rawValues.append(element.name.text)
      }
    }
  }
  return RexEnumModel(name: enumDecl.name.text, rawType: rawType, cases: cases, rawValues: rawValues)
}

/// The stored properties of a record whose type isn't written out (`var focused = false`). Rust, the manifest and the
/// Node half all need the type, and a macro sees only syntax, so such a field would silently not cross: `@RexRecord`
/// and `rex-apple-scan` report each one as an error instead.
public func untypedRecordFields(_ structDecl: StructDeclSyntax) -> [(name: String, binding: PatternBindingSyntax)] {
  var untyped: [(name: String, binding: PatternBindingSyntax)] = []
  for item in structDecl.memberBlock.members {
    guard let varDecl = item.decl.as(VariableDeclSyntax.self),
      !varDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.lazy) })
    else {
      continue
    }
    // Each binding needs its own annotation: in `var a, b: Int` the model would see only `b`.
    for binding in varDecl.bindings where binding.accessorBlock == nil && binding.typeAnnotation == nil {
      untyped.append((binding.pattern.trimmedDescription, binding))
    }
  }
  return untyped
}

public func untypedRecordFieldMessage(_ name: String, record: String) -> String {
  "@RexRecord '\(record)': the field '\(name)' has no type annotation, so it can't cross to Rust or Node. Write its type out (for example 'var \(name): Bool = false')"
}

// MARK: - Unions

/// Whether an enum is marked `@RexUnion`.
public func isRexUnion(_ enumDecl: EnumDeclSyntax) -> Bool {
  attribute(named: "RexUnion", of: enumDecl) != nil
}

/// A `@RexUnion` that can't cross to Rust: the node, and why.
public struct RexUnionIssue {
  public var node: Syntax
  public var message: String
  public var id: String
}

/// The union of a `@RexUnion` enum, and what keeps it from crossing (each case is a tag, carries one value, or carries
/// two or more labeled values, which cross as a record's fields).
public func unionModel(_ enumDecl: EnumDeclSyntax) -> (model: RexUnionModel, issues: [RexUnionIssue]) {
  let name = enumDecl.name.text
  var issues: [RexUnionIssue] = []
  if let generics = enumDecl.genericParameterClause {
    issues.append(
      RexUnionIssue(
        node: Syntax(generics),
        message: "@RexUnion '\(name)' can't be generic: its Rust type is the same in every build",
        id: "rex-union-generic"
      )
    )
  }
  var cases: [RexUnionModel.Case] = []
  for item in enumDecl.memberBlock.members {
    guard let caseDecl = item.decl.as(EnumCaseDeclSyntax.self) else { continue }
    for element in caseDecl.elements {
      let caseName = element.name.text
      let parameters = Array(element.parameterClause?.parameters ?? [])
      var values: [RexUnionModel.Value] = []
      for parameter in parameters {
        if containsClosure(parameter.type) {
          issues.append(
            RexUnionIssue(
              node: Syntax(parameter.type),
              message: "@RexUnion case '\(caseName)' can't carry a closure: a union's values cross to Rust as data",
              id: "rex-union-closure"
            )
          )
        } else if let (node, typeName) = firstJavaScriptOnlyType(in: parameter.type) {
          issues.append(
            RexUnionIssue(
              node: Syntax(node),
              message: "@RexUnion case '\(caseName)' carries '\(typeName)', which has no Rust form",
              id: "rex-union-javascript-only"
            )
          )
        } else if let node = firstSharedRef(in: parameter.type) {
          issues.append(
            RexUnionIssue(
              node: Syntax(node),
              message: "@RexUnion case '\(caseName)' can't carry a SharedRef: a platform object crosses to Rust only by itself, as a parameter, result or payload",
              id: "rex-union-shared-ref"
            )
          )
        }
        values.append(RexUnionModel.Value(label: parameter.firstName?.text, type: parameter.type.trimmedDescription))
      }
      if values.count > 1, values.contains(where: { $0.label == nil || $0.label == "_" }) {
        issues.append(
          RexUnionIssue(
            node: Syntax(element),
            message:
              "@RexUnion case '\(caseName)' carries \(values.count) values without a label on each: label them (`case \(caseName)(x: Int, y: Int)`), so they cross as the fields of a record, or carry one @RexRecord",
            id: "rex-union-unlabeled-values"
          )
        )
      }
      cases.append(RexUnionModel.Case(name: caseName, values: values))
    }
  }
  return (RexUnionModel(name: name, cases: cases), issues)
}

// MARK: - Specs

/// The arguments of `@RexSpec` (REX.md, Appendix A).
public struct RexSpecArguments: Sendable {
  public var name: String
  /// The implementing class, from `implementation: <Class>.self`.
  public var implementation: String
  public var fingerprints: [String: String]
  public var events: [String]
  public var observed: [String]
  public var rustOnly: [String]
  public var rustOnlyModule: Bool

  /// Reads the attribute; nil when an argument isn't written as Appendix A writes it.
  public init?(_ attribute: AttributeSyntax) {
    guard case .argumentList(let arguments) = attribute.arguments else { return nil }
    var name: String?
    var implementation: String?
    var fingerprints: [String: String]?
    var events: [String] = []
    var observed: [String] = []
    var rustOnly: [String] = []
    var rustOnlyModule = false
    for argument in arguments {
      let expression = argument.expression
      switch argument.label?.text {
      case "name": name = stringLiteralValue(expression)
      case "implementation":
        let text = expression.trimmedDescription
        guard text.hasSuffix(".self") else { return nil }
        implementation = String(text.dropLast(5))
      case "fingerprints":
        if let dictionary = expression.as(DictionaryExprSyntax.self) {
          var values: [String: String] = [:]
          if case .elements(let elements) = dictionary.content {
            for element in elements {
              guard let key = stringLiteralValue(element.key), let value = stringLiteralValue(element.value) else { return nil }
              values[key] = value
            }
          }
          fingerprints = values
        } else {
          return nil
        }
      case "events": events = stringArray(expression) ?? []
      case "observed": observed = stringArray(expression) ?? []
      case "rustOnly": rustOnly = stringArray(expression) ?? []
      case "rustOnlyModule": rustOnlyModule = expression.trimmedDescription == "true"
      default: return nil
      }
    }
    guard let name, let implementation, let fingerprints else { return nil }
    self.name = name
    self.implementation = implementation
    self.fingerprints = fingerprints
    self.events = events
    self.observed = observed
    self.rustOnly = rustOnly
    self.rustOnlyModule = rustOnlyModule
  }
}

func stringLiteralValue(_ expression: ExprSyntax) -> String? {
  guard let literal = expression.as(StringLiteralExprSyntax.self) else { return nil }
  if literal.segments.isEmpty { return "" }
  guard literal.segments.count == 1, let segment = literal.segments.first?.as(StringSegmentSyntax.self) else { return nil }
  return segment.content.text
}

func stringArray(_ expression: ExprSyntax) -> [String]? {
  guard let array = expression.as(ArrayExprSyntax.self) else { return nil }
  return array.elements.compactMap { stringLiteralValue($0.expression) }
}

/// Whether a property requirement has a setter (`{ get set }`).
func hasSetter(_ binding: PatternBindingSyntax) -> Bool {
  guard let accessors = binding.accessorBlock?.accessors, case .accessors(let list) = accessors else { return false }
  return list.contains { $0.accessorSpecifier.tokenKind == .keyword(.set) }
}

/// The name token of a function or property requirement.
func memberNameToken(_ decl: DeclSyntax) -> TokenSyntax? {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) { return funcDecl.name }
  return decl.as(VariableDeclSyntax.self)?.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier
}

/// The `@RexSpec` attribute of a protocol.
public func rexSpecAttribute(_ decl: some SyntaxProtocol) -> AttributeSyntax? {
  attribute(named: "RexSpec", of: decl)
}
