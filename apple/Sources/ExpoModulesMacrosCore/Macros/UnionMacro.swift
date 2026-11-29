import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Member + extension macro applied to an `enum` whose cases each carry one associated value: a typed
/// union of the payload types (`A | B | C` in TypeScript). The enum is a tagged union at the Swift
/// level, so the author switches over it exhaustively with each payload keeping its static type, and
/// the macro synthesizes the conversion surface that makes it a JS boundary type:
///
/// - `decodableKinds`: the union of the payloads' `decodableKinds`, the JS kinds the union can decode.
/// - `decode(_:in:)`: an ordered decode that tries each case's payload converter in declaration order
///   and returns the first case that decodes; when none does, it throws
///   `Exceptions.UnionCaseMismatch` naming the union, the JS kind received, and the alternatives.
///   Only the overload taking a borrowed `JavaScriptUnownedValue` is emitted. The overload taking an
///   owning `JavaScriptValue` comes from the `JavaScriptDecodable` default, which borrows the value
///   and calls this one.
/// - `encode(_:in:)`: a `switch` over the cases, encoding the payload through its own type.
/// - `as(_:)`: one throwing overload per case, keyed by the payload's metatype, returning that payload
///   (`try source.as(String.self)` is `String`; `try? source.as(String.self)` is `String?`). It unwraps
///   by type without naming the case and throws `Exceptions.UnionCaseMismatch` when the union holds a
///   different case. Since a payload type may appear only once, each overload is unambiguous, and asking
///   for a type the union doesn't carry is a compile error.
///
/// The type is auto-conformed to `JavaScriptDecodable` and `JavaScriptEncodable`, so it can be a `@JS`
/// argument or return value, an `@Event` payload, or nested inside an optional, array, or dictionary.
/// Author-facing shape:
///
///   @Union
///   enum Source {
///     case text(String)
///     case options(SourceOptions)   // a @Record
///   }
///
/// Discrimination is structural and order-dependent: the first case whose payload decodes wins. When
/// two payload shapes overlap (two records with compatible fields, `Int` and `Double`), the earlier
/// case matches; the author orders the more specific case first. A case may not repeat another case's
/// payload type, since it could never be chosen. A case after a `JavaScriptValue` case, or with a
/// number-only payload after a `Double`, `Float` or `CGFloat` case, can't be chosen either, so the macro
/// warns about it.
///
/// The named-union counterpart of core's `Either`: any number of named cases instead of two anonymous
/// slots, no `Any?` box, and an exhaustive `switch` as the primary way to read it (`as(_:)` covers the
/// one-type lookup `Either.as(_:)` offered, with the same throwing shape).
public struct UnionMacro: MemberMacro, ExtensionMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    let union = try validatedUnion(of: declaration, in: context.lexicalContext)
    diagnoseUnreachableCases(of: declaration, in: context)
    let shadowingNames = declaredValueAndFunctionMemberNames(in: declaration)

    var members: [DeclSyntax] = []

    // A single never-called member that makes the compiler verify each payload type converts both
    // ways. Each case keeps its own named assertion inside, so the conformance diagnostic names the
    // offending case (see `typeConformanceAssertions`). Emitted first so a non-conforming payload
    // reports the clear "requires that '…' conform to …" error ahead of the noisier "no member
    // 'decode'"/"'encode'" errors from the conversion code below.
    let assertions = union.cases.map { ConformanceAssertion(name: $0.name, types: [$0.payloadType]) }
    if let assertionMember = typeConformanceAssertions(
      for: assertions,
      constraint: javaScriptCodableProtocolName,
      shadowingNames: shadowingNames
    ) {
      members.append(assertionMember)
    }

    members.append(decodableKindsProperty(union: union, shadowingNames: shadowingNames))
    members.append(decodeMethod(union: union, shadowingNames: shadowingNames))
    members.append(encodeMethod(union: union, shadowingNames: shadowingNames))
    members.append(encodeIntoSlotMethod(union: union, shadowingNames: shadowingNames))
    members.append(contentsOf: accessorMethods(union: union))
    members.append(payloadTypeNameProperty(union: union))
    return members
  }

  /// Auto-conforms the enum to `JavaScriptDecodable` and `JavaScriptEncodable`, the protocols whose
  /// requirements are exactly the `decode`/`encode` members synthesized above. A conformance the author
  /// already spelled out in the inheritance clause is not repeated.
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    // Diagnostics are owned by the member expansion; an invalid declaration silently emits no extension
    // here, so each error is reported once and no witness-less conformance piles "does not conform"
    // errors on top of it.
    guard (try? validatedUnion(of: declaration, in: context.lexicalContext)) != nil else {
      return []
    }
    // The compiler hands over only the conformances the type still lacks; the test harness passes the
    // declared list verbatim, so filter against the inheritance clause here as well.
    let missing = protocols.filter { protocolType in
      guard let name = baseIdentifier(of: protocolType) else {
        return true
      }
      return !inheritsProtocol(named: name, in: declaration)
    }
    guard !missing.isEmpty else {
      return []
    }

    // `nonisolated` keeps the conformances usable on the JavaScript thread when the module builds with
    // a default isolation, which would otherwise isolate them to the main actor.
    let conformances = missing.map { "nonisolated \($0.trimmedDescription)" }.joined(separator: ", ")
    let ext: DeclSyntax = """
      extension \(type.trimmed): \(raw: conformances) {}
      """
    guard let extDecl = ext.as(ExtensionDeclSyntax.self) else {
      return []
    }
    return [extDecl]
  }
}

// MARK: - Union model

/// A validated `@Union` enum: its spelled name (for the mismatch error), its self-reference names
/// (for detecting recursive payloads in `decodableKinds`), and its cases in declaration order.
private struct UnionType {
  let name: String
  let selfNames: Set<String>
  let cases: [UnionCase]
}

/// One alternative of the union: the case name, its single payload type as written (and syntax), and
/// the payload's argument label when the author gave it one (`case id(value: Int)`).
private struct UnionCase {
  let name: String
  let payloadType: String
  let payloadTypeSyntax: TypeSyntax
  let payloadLabel: String?

  /// The expression constructing this case from a `payload` local: `.id(payload)`, or
  /// `.id(value: payload)` for a labeled associated value.
  var construction: String {
    if let payloadLabel {
      return ".\(name)(\(argumentLabel(for: payloadLabel)): payload)"
    }
    return ".\(name)(payload)"
  }

  /// The pattern binding this case's payload to a `payload` local in a `switch`.
  var pattern: String {
    return ".\(name)(let payload)"
  }
}

/// Reads and validates the union off the attached declaration. Every check is a compile error located
/// on the offending node: the macro must be on a non-generic `enum` with at least one case, and every
/// case must carry exactly one associated value that holds no closure, its payload type distinct from
/// every earlier case's.
private func validatedUnion(
  of declaration: some DeclGroupSyntax,
  in lexicalContext: [Syntax]
) throws -> UnionType {
  guard let enumDecl = declaration.as(EnumDeclSyntax.self) else {
    throw MacroExpansionErrorMessage("@Union can only be applied to an enum")
  }
  if let genericParameterClause = enumDecl.genericParameterClause {
    throw DiagnosticsError(diagnostics: [
      Diagnostic(
        node: genericParameterClause,
        message: UnionDiagnosticMessage(
          "@Union cannot be applied to a generic enum: each case's payload type must be concrete so the macro can select its converter",
          id: "union-generic-enum"
        )
      )
    ])
  }

  var cases: [UnionCase] = []
  var seenPayloadTypes: [String: String] = [:]
  var diagnostics: [Diagnostic] = []

  for member in enumDecl.memberBlock.members {
    guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else {
      continue
    }
    for element in caseDecl.elements {
      let name = element.name.text
      guard let parameters = element.parameterClause?.parameters, !parameters.isEmpty else {
        diagnostics.append(
          Diagnostic(
            node: element,
            message: UnionDiagnosticMessage(
              "@Union case '\(name)' must carry exactly one associated value: the type this alternative decodes from. A payload-less enum is not a union. Make it a raw-value enum conforming to 'Enumerable' instead",
              id: "union-case-without-payload"
            )
          )
        )
        continue
      }
      guard parameters.count == 1, let parameter = parameters.first else {
        diagnostics.append(
          Diagnostic(
            node: element,
            message: UnionDiagnosticMessage(
              "@Union case '\(name)' must carry exactly one associated value, but has \(parameters.count). Group them in a @Record type and use it as the single payload",
              id: "union-case-with-multiple-payloads"
            )
          )
        )
        continue
      }

      // A default on the associated value can never apply: the macro constructs the case from the
      // decoded JS value every time, and there is no "omitted" slot the way a `@Record` property has.
      // Left in place it would read as a JS-side default that doesn't exist, so it's rejected with a
      // fix-it that removes it.
      if let defaultValue = parameter.defaultValue {
        diagnostics.append(defaultValueDiagnostic(for: parameter, defaultValue: defaultValue, caseName: name))
        continue
      }

      // A payload is decoded from and encoded to JavaScript, and a native closure can't be encoded.
      if let payloadClosure = firstFunctionType(in: parameter.type) {
        diagnostics.append(
          Diagnostic(
            node: payloadClosure,
            message: UnionDiagnosticMessage(
              "@Union case '\(name)' can't carry a closure: the payload is also encoded to JavaScript, and a native closure can't be encoded",
              id: "union-closure-payload"
            )
          )
        )
        continue
      }

      // `()` / `Void` has no value to decode and can't appear in expression/metatype position.
      if isVoidTypeSyntax(parameter.type) {
        diagnostics.append(
          Diagnostic(
            node: parameter.type,
            message: UnionDiagnosticMessage(
              "@Union case '\(name)' can't carry '\(parameter.type.trimmedDescription)': 'Void' has no value to decode from JavaScript. Use a concrete payload type instead",
              id: "union-void-payload"
            )
          )
        )
        continue
      }

      // Free-form `Any` types can't conform to `JavaScriptDecodable` or `JavaScriptEncodable` and have
      // no `decodableKinds` for union discrimination.
      if mentionsFreeFormAny(parameter.type) {
        diagnostics.append(
          Diagnostic(
            node: parameter.type,
            message: UnionDiagnosticMessage(
              "@Union case '\(name)' can't carry the free-form type '\(parameter.type.trimmedDescription)': a union discriminates cases through 'JavaScriptDecodable' and 'JavaScriptEncodable', which types holding 'Any' can't conform to. Use a concrete type, a @Record, or 'JavaScriptValue' instead",
              id: "union-free-form-payload"
            )
          )
        )
        continue
      }

      let payloadType = parameter.type.trimmedDescription
      // Alternatives decode in declaration order and the first success wins, so a case whose payload
      // type repeats an earlier case's (even under a different sugar or module-qualified spelling) is
      // unreachable and would emit colliding `as(_:)` overloads.
      let normalizedType = canonicalTypeKey(parameter.type)
      if let earlierCase = seenPayloadTypes[normalizedType] {
        diagnostics.append(
          Diagnostic(
            node: element,
            message: UnionDiagnosticMessage(
              "@Union case '\(name)' repeats the payload type '\(payloadType)' of case '\(earlierCase)' and can never be decoded: alternatives are tried in declaration order and the first match wins",
              id: "union-duplicate-payload-type"
            )
          )
        )
        continue
      }
      seenPayloadTypes[normalizedType] = name

      // `firstName` is the associated value's label (`case id(value: Int)`); a `_` label is the same as
      // none for construction purposes.
      let label = parameter.firstName.flatMap { $0.tokenKind == .wildcard ? nil : $0.text }
      cases.append(
        UnionCase(name: name, payloadType: payloadType, payloadTypeSyntax: parameter.type, payloadLabel: label)
      )
    }
  }

  if !diagnostics.isEmpty {
    throw DiagnosticsError(diagnostics: diagnostics)
  }
  if cases.isEmpty {
    throw MacroExpansionErrorMessage("@Union requires at least one case carrying an associated value")
  }
  return UnionType(
    name: enumDecl.name.text,
    selfNames: unionSelfNames(of: enumDecl, in: lexicalContext),
    cases: cases
  )
}

/// Every spelling that refers to `enumDecl` inside its own body: `Self`, its bare name, and
/// enclosing-type-qualified paths such as `Outer.Node`.
private func unionSelfNames(of enumDecl: EnumDeclSyntax, in lexicalContext: [Syntax]) -> Set<String> {
  let bareName = withoutBackticks(enumDecl.name.text)
  var names: Set<String> = ["Self", bareName]
  var enclosingParts: [String] = []
  for node in lexicalContext {
    if node.id == enumDecl.id {
      continue
    }
    if let structDecl = node.as(StructDeclSyntax.self) {
      enclosingParts.append(withoutBackticks(structDecl.name.text))
    } else if let classDecl = node.as(ClassDeclSyntax.self) {
      enclosingParts.append(withoutBackticks(classDecl.name.text))
    } else if let enclosingEnum = node.as(EnumDeclSyntax.self) {
      enclosingParts.append(withoutBackticks(enclosingEnum.name.text))
    } else if let actorDecl = node.as(ActorDeclSyntax.self) {
      enclosingParts.append(withoutBackticks(actorDecl.name.text))
    } else if let extensionDecl = node.as(ExtensionDeclSyntax.self) {
      let extended = extensionDecl.extendedType.trimmedDescription
        .split(separator: ".")
        .map { withoutBackticks(String($0).filter { !$0.isWhitespace }) }
      enclosingParts.append(contentsOf: extended.reversed())
    }
  }
  var prefix = bareName
  for part in enclosingParts {
    prefix = "\(part).\(prefix)"
    names.insert(prefix)
  }
  return names
}

/// The payload types whose decode accepts every JavaScript number: they convert the number with
/// `asDouble()`, so they never fail on one.
private let anyNumberPayloadTypes: Set<String> = ["Double", "Float", "CGFloat"]

/// The payload types that decode only a JavaScript number, so a case before them with a type of
/// `anyNumberPayloadTypes` decodes every value they could. `Int`, `Int64`, `UInt` and `UInt64` aren't
/// listed, since they also decode a `bigint`.
private let numberOnlyPayloadTypes: Set<String> = [
  "Double", "Float", "CGFloat", "Int8", "Int16", "Int32", "UInt8", "UInt16", "UInt32",
]

/// Warns about each case that an earlier case always decodes first, so it is never chosen. Cases are
/// tried in declaration order and the first that decodes wins. The macro knows that only for some
/// payload types: a `JavaScriptValue` payload decodes every value, and a floating-point payload every
/// number, so a later case that decodes only numbers can't be reached. Types with the same spelling
/// are reported as an error by `validatedUnion`, which runs first.
private func diagnoseUnreachableCases(of declaration: some DeclGroupSyntax, in context: some MacroExpansionContext) {
  var catchAllCase: (name: TokenSyntax, type: String)?
  var anyNumberCase: (name: TokenSyntax, type: String)?
  var optionalAnyNumberCase: (name: TokenSyntax, type: String)?
  var optionalByBaseType: [String: (name: TokenSyntax, type: String)] = [:]

  for member in declaration.memberBlock.members {
    guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else {
      continue
    }
    for element in caseDecl.elements {
      guard let parameter = element.parameterClause?.parameters.first else {
        continue
      }
      let (innerType, optionalDepth) = peelOptionalLayers(of: parameter.type)
      let innerName = unqualifiedPayloadTypeName(innerType)
      let canonicalInner = canonicalTypeKey(innerType)
      let writtenType = parameter.type.trimmedDescription

      let reason: String?
      let earlier: (name: TokenSyntax, type: String)?
      if let catchAllCase {
        earlier = catchAllCase
        reason = "'\(catchAllCase.type)' decodes every JavaScript value"
      } else if optionalDepth == 0, let anyNumberCase, numberOnlyPayloadTypes.contains(innerName) {
        earlier = anyNumberCase
        reason = "'\(anyNumberCase.type)' decodes every JavaScript number, and '\(innerName)' decodes only numbers"
      } else if optionalDepth > 0, let optionalAnyNumberCase, numberOnlyPayloadTypes.contains(innerName) {
        earlier = optionalAnyNumberCase
        reason =
          "'\(optionalAnyNumberCase.type)' decodes every JavaScript number, null, and undefined, and '\(writtenType)' decodes only those"
      } else if let earlierOptional = optionalByBaseType[canonicalInner] {
        earlier = earlierOptional
        reason = "'\(earlierOptional.type)' already decodes every value that '\(writtenType)' can decode"
      } else {
        earlier = nil
        reason = nil
      }

      if let earlier, let reason {
        let name = element.name.text
        context.diagnose(
          Diagnostic(
            node: element,
            message: UnionDiagnosticMessage(
              "@Union case '\(name)' is never decoded: case '\(earlier.name.text)' is tried first, and \(reason). Move case '\(name)' before case '\(earlier.name.text)'",
              id: "union-unreachable-case",
              severity: .warning
            ),
            notes: [
              Note(
                node: Syntax(earlier.name),
                message: UnionNoteMessage(
                  "case '\(earlier.name.text)' is declared here",
                  id: "union-unreachable-case-earlier"
                )
              )
            ]
          )
        )
        continue
      }

      let displayType = optionalDepth == 0 ? innerName : writtenType
      if innerName == "JavaScriptValue" {
        catchAllCase = (element.name, displayType)
      } else if anyNumberPayloadTypes.contains(innerName) {
        if anyNumberCase == nil {
          anyNumberCase = (element.name, displayType)
        }
        if optionalDepth > 0 && optionalAnyNumberCase == nil {
          optionalAnyNumberCase = (element.name, writtenType)
        }
      }
      if optionalDepth > 0 && optionalByBaseType[canonicalInner] == nil {
        optionalByBaseType[canonicalInner] = (element.name, writtenType)
      }
    }
  }
}

/// Peels any outer parentheses and optional layers (`T?`, `T!`, `Optional<T>`, `Swift.Optional<T>`),
/// returning the underlying type and how many optional layers were stripped.
private func peelOptionalLayers(of type: TypeSyntax) -> (TypeSyntax, Int) {
  var current = withoutParentheses(type)
  var depth = 0
  while let wrapped = optionalWrappedType(current) {
    depth += 1
    current = withoutParentheses(wrapped)
  }
  return (current, depth)
}

/// The name of a payload type without enclosing parentheses, escaping backticks, or standard module
/// qualifiers, such as `Swift.Double`, `` `Double` ``, or `(Double)`.
private func unqualifiedPayloadTypeName(_ type: TypeSyntax) -> String {
  let inner = withoutParentheses(type)
  if let identifier = inner.as(IdentifierTypeSyntax.self), identifier.genericArgumentClause == nil {
    return withoutBackticks(identifier.name.text)
  }
  let modules = ["Swift", "CoreGraphics", "CoreFoundation", "Foundation", "ExpoModulesCore", "ExpoModulesJSI"]
  if let memberType = inner.as(MemberTypeSyntax.self),
    memberType.genericArgumentClause == nil,
    let base = memberType.baseType.as(IdentifierTypeSyntax.self),
    base.genericArgumentClause == nil,
    modules.contains(withoutBackticks(base.name.text))
  {
    return withoutBackticks(memberType.name.text)
  }
  return inner.trimmedDescription
}

// MARK: - Synthesized members

/// `decode(_:in:)`: tries each case's payload converter in declaration order and returns the first
/// case that decodes. Only the overload taking a borrowed `JavaScriptUnownedValue` is emitted; the
/// overload taking an owning `JavaScriptValue` comes from the `JavaScriptDecodable` default, which
/// borrows the value and calls this one. Each payload decode receives the same borrowed value. The
/// value's kind is read once, and each candidate is gated on its payload's `decodableKinds`, so a case
/// that can't accept that kind is skipped with a mask test instead of a thrown and discarded error. A
/// `do`/`catch` turns a candidate's failure into "try the next one" without erasing the payload (each
/// `payload` local keeps its concrete type, and optional payloads such as `String?` or a typealias of
/// one aren't flattened by `try?` when decoding `null`/`undefined` as `nil`); the candidate's own
/// error is discarded, since with several alternatives there is no single failure to surface. When no
/// alternative accepts the value the factory throws `Exceptions.UnionCaseMismatch`, naming the union,
/// the JS kind of the value received, and every payload type the union accepts.
/// `JavaScriptUnownedValue` has no `kind`, so the error reads it from an owning copy; the copy is made
/// only on this failure path.
private func decodeMethod(union: UnionType, shadowingNames: Set<String>) -> DeclSyntax {
  var aliases = PayloadAliasScope(shadowingNames: shadowingNames)
  var lines: [String] = ["  let kind = JavaScriptValueKinds(of: value)"]
  for unionCase in union.cases {
    let conversion = aliases.conversion(for: unionCase, usage: .decode)
    lines.append("  if \(conversion.decodableKindsExpression).contains(kind) {")
    lines.append("    do {")
    lines.append("      let payload = try \(conversion.decodeExpression(of: "value"))")
    lines.append("      return \(unionCase.construction)")
    lines.append("    } catch {}")
    lines.append("  }")
  }
  let expected = union.cases.map { swiftStringLiteral($0.payloadType) }.joined(separator: ", ")
  let unionName = swiftStringLiteral(withoutBackticks(union.name))
  let mismatch =
    "(unionName: \(unionName), received: value.copied(in: runtime).kind.rawValue, expected: [\(expected)])"
  lines.append("  throw Exceptions.UnionCaseMismatch(\(mismatch))")
  let body = (aliases.aliasLines + lines).joined(separator: "\n")
  return """
    @JavaScriptActor
    public static func decode(_ value: borrowing JavaScriptUnownedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
    \(raw: body)
    }
    """
}

/// `decodableKinds`: the union of the payloads' kinds, so a union nested in another union, or wrapped
/// in an optional, is skipped as precisely as its payloads are. For a recursive payload that mentions
/// the union itself (such as `[Node]` or `Node?`), emits only the non-recursive container kinds so
/// evaluating `decodableKinds` never recurses into itself.
private func decodableKindsProperty(union: UnionType, shadowingNames: Set<String>) -> DeclSyntax {
  var aliases = PayloadAliasScope(shadowingNames: shadowingNames)
  var kinds: [String] = []
  var seenRecursiveKinds: Set<String> = []
  for unionCase in union.cases {
    if !mentionsUnionType(unionCase.payloadTypeSyntax, unionNames: union.selfNames) {
      if let tuple = tupleConversion(of: unionCase.payloadTypeSyntax) {
        kinds.append(tuple.decodableKindsExpression)
      } else {
        let conversion = aliases.conversion(for: unionCase, usage: .decode)
        kinds.append(conversion.decodableKindsExpression)
      }
    } else if let tuple = tupleConversion(of: unionCase.payloadTypeSyntax) {
      kinds.append(tuple.decodableKindsExpression)
    } else {
      for contribution in recursiveKindsContributions(of: unionCase.payloadTypeSyntax, unionNames: union.selfNames) {
        if seenRecursiveKinds.insert(contribution).inserted {
          kinds.append(contribution)
        }
      }
    }
  }
  // An option set's array literal is the union of its elements, which reads like the case list. The
  // optimizer folds it to a constant after specialization, the same as a chain of `union(_:)` calls.
  let expression: String
  if kinds.isEmpty {
    expression = "[]"
  } else if kinds.count == 1 {
    expression = kinds[0]
  } else {
    expression = "[\(kinds.joined(separator: ", "))]"
  }
  let body = (aliases.aliasLines + ["  return \(expression)"]).joined(separator: "\n")
  return """
    nonisolated public static var decodableKinds: JavaScriptValueKinds {
    \(raw: body)
    }
    """
}

/// True when `type` references the union itself (directly or nested inside any container/generic
/// argument), meaning evaluating `<type>.decodableKinds` inside the union's own `decodableKinds`
/// could recurse infinitely.
private func mentionsUnionType(_ type: TypeSyntax, unionNames: Set<String>) -> Bool {
  let inner = withoutParentheses(type)
  if let attributed = inner.as(AttributedTypeSyntax.self) {
    return mentionsUnionType(attributed.baseType, unionNames: unionNames)
  }
  if let optional = inner.as(OptionalTypeSyntax.self) {
    return mentionsUnionType(optional.wrappedType, unionNames: unionNames)
  }
  if let iuo = inner.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
    return mentionsUnionType(iuo.wrappedType, unionNames: unionNames)
  }
  if let array = inner.as(ArrayTypeSyntax.self) {
    return mentionsUnionType(array.element, unionNames: unionNames)
  }
  if let dict = inner.as(DictionaryTypeSyntax.self) {
    return mentionsUnionType(dict.key, unionNames: unionNames)
      || mentionsUnionType(dict.value, unionNames: unionNames)
  }
  if let tuple = inner.as(TupleTypeSyntax.self) {
    return tuple.elements.contains { mentionsUnionType($0.type, unionNames: unionNames) }
  }
  if let identifier = inner.as(IdentifierTypeSyntax.self) {
    if identifier.genericArgumentClause == nil && unionNames.contains(withoutBackticks(identifier.name.text)) {
      return true
    }
    return genericArgumentsMentionUnion(identifier.genericArgumentClause, unionNames: unionNames)
  }
  if let member = inner.as(MemberTypeSyntax.self) {
    let qualified = qualifiedTypePath(of: member)
    if member.genericArgumentClause == nil, let qualified, unionNames.contains(qualified) {
      return true
    }
    return mentionsUnionType(member.baseType, unionNames: unionNames)
      || genericArgumentsMentionUnion(member.genericArgumentClause, unionNames: unionNames)
  }
  if let someOrAny = inner.as(SomeOrAnyTypeSyntax.self) {
    return mentionsUnionType(someOrAny.constraint, unionNames: unionNames)
  }
  if let composition = inner.as(CompositionTypeSyntax.self) {
    return composition.elements.contains { mentionsUnionType($0.type, unionNames: unionNames) }
  }
  return false
}

private func genericArgumentsMentionUnion(_ clause: GenericArgumentClauseSyntax?, unionNames: Set<String>) -> Bool {
  guard let clause else {
    return false
  }
  return clause.arguments.contains { arg in
    guard case .type(let argType) = arg.argument else {
      return false
    }
    return mentionsUnionType(argType, unionNames: unionNames)
  }
}

/// The non-recursive `JavaScriptValueKinds` contributions added by a recursive payload type (the
/// least fixed point of standard containers wrapping the union, or `JavaScriptValueKinds.all` for an
/// unknown generic container).
private func recursiveKindsContributions(of type: TypeSyntax, unionNames: Set<String>) -> [String] {
  let inner = withoutParentheses(type)
  if let attributed = inner.as(AttributedTypeSyntax.self) {
    return recursiveKindsContributions(of: attributed.baseType, unionNames: unionNames)
  }
  if isDirectUnionSelfReference(inner, unionNames: unionNames) {
    return []
  }
  if let wrapped = optionalWrappedType(inner) {
    return [".null", ".undefined"] + recursiveKindsContributions(of: wrapped, unionNames: unionNames)
  }
  if let element = arrayElementType(inner) ?? setElementType(inner) {
    return [".object"] + recursiveKindsContributions(of: element, unionNames: unionNames)
  }
  if dictionaryKeyValueTypes(inner) != nil {
    return [".object"]
  }
  return ["JavaScriptValueKinds.all"]
}

private func isDirectUnionSelfReference(_ type: TypeSyntax, unionNames: Set<String>) -> Bool {
  if let identifier = type.as(IdentifierTypeSyntax.self), identifier.genericArgumentClause == nil {
    return unionNames.contains(withoutBackticks(identifier.name.text))
  }
  if let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
    let qualified = qualifiedTypePath(of: member)
  {
    return unionNames.contains(qualified)
  }
  return false
}

private func qualifiedTypePath(of member: MemberTypeSyntax) -> String? {
  var parts: [String] = [withoutBackticks(member.name.text)]
  var current = member.baseType
  while let nested = current.as(MemberTypeSyntax.self) {
    guard nested.genericArgumentClause == nil else {
      return nil
    }
    parts.append(withoutBackticks(nested.name.text))
    current = nested.baseType
  }
  guard let root = current.as(IdentifierTypeSyntax.self), root.genericArgumentClause == nil else {
    return nil
  }
  parts.append(withoutBackticks(root.name.text))
  return parts.reversed().joined(separator: ".")
}

/// `encode(_:in:)`: a `switch` over the cases, each encoding its payload through the payload type's
/// own `encode`. Exhaustive by construction, so a case added later without re-expansion can't slip
/// through silently.
private func encodeMethod(union: UnionType, shadowingNames: Set<String>) -> DeclSyntax {
  var aliases = PayloadAliasScope(shadowingNames: shadowingNames)
  var lines: [String] = ["  switch value {"]
  for unionCase in union.cases {
    let conversion = aliases.conversion(for: unionCase, usage: .encode)
    lines.append("  case \(unionCase.pattern):")
    lines.append("    return try \(conversion.encodeExpression(of: "payload"))")
  }
  lines.append("  }")
  let body = (aliases.aliasLines + lines).joined(separator: "\n")
  return """
    @JavaScriptActor
    public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
    \(raw: body)
    }
    """
}

/// `encode(_:into:in:)`: the same `switch` as `encode(_:in:)`, with each payload encoded straight into the
/// slot through the payload type's own `encode(_:into:in:)`. A payload that is a number, a boolean or a
/// string is then constructed in the slot (an array element, an argument or a result), with no
/// `JavaScriptValue` in between.
private func encodeIntoSlotMethod(union: UnionType, shadowingNames: Set<String>) -> DeclSyntax {
  var aliases = PayloadAliasScope(shadowingNames: shadowingNames)
  var lines: [String] = ["  switch value {"]
  for unionCase in union.cases {
    let conversion = aliases.conversion(for: unionCase, usage: .encode)
    lines.append("  case \(unionCase.pattern):")
    lines.append("    try \(conversion.encodeCall(of: "payload", into: "slot"))")
  }
  lines.append("  }")
  let body = (aliases.aliasLines + lines).joined(separator: "\n")
  return """
    @JavaScriptActor
    public static func encode(
      _ value: Self,
      into slot: borrowing JavaScriptValue.Slot,
      in runtime: borrowing JavaScriptRuntime
    ) throws {
    \(raw: body)
    }
    """
}

/// `as(_:)`: a typed accessor per case, selected by the payload's metatype rather than the case name,
/// so a caller that only knows the type it wants writes `try value.as(String.self)` and gets a `String`.
/// When
/// the union holds a different case it throws `Exceptions.UnionCaseMismatch`, the same error `decode`
/// throws, with the held case's payload type as `received` and the requested type as `expected`. The
/// overloads can't collide because a payload type appears in at most one case (enforced above), and a
/// metatype the union doesn't carry fails to resolve at compile time. `as` is a keyword, so the
/// declaration is backticked; a call site after a dot (`value.as(…)`) needs no backticks. The parameter
/// is spelled in expression form (`T!` rewritten to `T?`), since `T!.Type` isn't valid.
private func accessorMethods(union: UnionType) -> [DeclSyntax] {
  let unionName = swiftStringLiteral(withoutBackticks(union.name))
  return union.cases.map { unionCase in
    let payloadType = expressionType(unionCase.payloadType)
    let expectedLiteral = swiftStringLiteral(unionCase.payloadType)
    let mismatch =
      "(unionName: \(unionName), received: _payloadTypeName, expected: [\(expectedLiteral)])"
    return """
      nonisolated public func `as`(_ type: \(raw: payloadType).Type) throws -> \(raw: payloadType) {
        if case \(raw: unionCase.pattern) = self {
          return payload
        }
        throw Exceptions.UnionCaseMismatch(\(raw: mismatch))
      }
      """
  }
}

/// `_payloadTypeName`: the spelled payload type of the case the union currently holds, as written in the
/// declaration, so every `as(_:)` overload reports the actual type in its mismatch error through one
/// shared `switch` instead of each overload enumerating the other cases.
private func payloadTypeNameProperty(union: UnionType) -> DeclSyntax {
  var lines: [String] = ["  switch self {"]
  for unionCase in union.cases {
    lines.append("  case .\(unionCase.name):")
    lines.append("    return \(swiftStringLiteral(unionCase.payloadType))")
  }
  lines.append("  }")
  let body = lines.joined(separator: "\n")
  return """
    nonisolated private var _payloadTypeName: String {
    \(raw: body)
    }
    """
}

// MARK: - Diagnostics

/// The error for a default value on a case's associated value, attached to the `= …` clause and carrying
/// a fix-it that deletes it (trimming the space the type carried before the `=`).
private func defaultValueDiagnostic(
  for parameter: EnumCaseParameterSyntax,
  defaultValue: InitializerClauseSyntax,
  caseName: String
) -> Diagnostic {
  let fixIt = FixIt(
    message: UnionFixItMessage("Remove the default value", id: "union-remove-default-value"),
    changes: [
      .replace(
        oldNode: Syntax(parameter),
        newNode: Syntax(
          parameter
            .with(\.type, parameter.type.with(\.trailingTrivia, []))
            .with(\.defaultValue, nil)
        )
      )
    ]
  )
  let message = UnionDiagnosticMessage(
    "@Union case '\(caseName)' cannot give its associated value a default: the payload is always decoded from the JavaScript value, so the default would never apply. Remove '\(defaultValue.trimmedDescription)'",
    id: "union-case-default-value"
  )
  return Diagnostic(node: defaultValue, message: message, fixIts: [fixIt])
}

private struct UnionDiagnosticMessage: DiagnosticMessage {
  let message: String
  let diagnosticID: MessageID
  let severity: DiagnosticSeverity

  init(_ message: String, id: String, severity: DiagnosticSeverity = .error) {
    self.message = message
    self.diagnosticID = MessageID(domain: "ExpoModulesMacros", id: id)
    self.severity = severity
  }
}

private struct UnionNoteMessage: NoteMessage {
  let message: String
  let noteID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.noteID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}

private struct UnionFixItMessage: FixItMessage {
  let message: String
  let fixItID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.fixItID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}

/// Allocates deduplicated local `typealias _Payload<n> = <Type>` declarations for expression-position
/// payload type references (including `.conforming` leaves inside tuples) that would otherwise be
/// shadowed by non-type members or cases declared on the union.
private struct PayloadAliasScope {
  let shadowingNames: Set<String>
  var reservedNames: Set<String>
  var aliasesByType: [String: String] = [:]
  var aliasLines: [String] = []
  var nextIndex = 0

  init(shadowingNames: Set<String>) {
    self.shadowingNames = shadowingNames
    self.reservedNames = shadowingNames
  }

  mutating func alias(for type: String) -> String {
    let spelled = expressionType(type)
    if let existing = aliasesByType[spelled] {
      return existing
    }
    while reservedNames.contains("_Payload\(nextIndex)") {
      nextIndex += 1
    }
    let name = "_Payload\(nextIndex)"
    nextIndex += 1
    reservedNames.insert(name)
    aliasesByType[spelled] = name
    aliasLines.append("  typealias \(name) = \(spelled)")
    return name
  }

  mutating func conversion(for unionCase: UnionCase, usage: TupleConversion.Usage) -> TupleConversion {
    let base = tupleConversion(of: unionCase.payloadType) ?? .conforming(type: unionCase.payloadType)
    return base.aliasingShadowedTypes(in: shadowingNames, usage: usage) { self.alias(for: $0) }
  }
}
