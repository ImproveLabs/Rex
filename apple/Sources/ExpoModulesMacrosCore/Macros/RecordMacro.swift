import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Member macro applied to a record type. Treats **every stored property** that is not
/// `static`, `private`, `fileprivate`, `lazy` or computed as a property — no `@Field` wrapper
/// needed — and synthesizes the conversion surface from the property's static type:
///
/// - an explicit memberwise `init` (so the static factories have a single construction point),
/// - `decode(_:in:)` and `encode(_:in:)` — the fast paths, reading each property straight off a JS
///   object and writing it straight into one,
/// - `from(object:appContext:)` and `toObject(appContext:)`, which forward to `decode` and `encode`,
/// - `toDictionary(appContext:)`, which puts each property into a `[String: Any]` dictionary,
/// - `from(dictionary:appContext:)`, which throws `RecordDictionaryConversionException`: a record
///   converts only from JavaScript values, so it can't be created from a native dictionary.
///
/// The type is auto-conformed to `Record` (a core protocol whose requirements are this surface); the
/// synthesized methods override `Record`'s reflection-based defaults, and the synthesized `decode` and
/// `encode` replace its default `JavaScriptCodable` witnesses. Author-facing shape — no conformance to
/// spell out:
///
///     @Record
///     struct Options {
///       var name: String          // required (non-optional, no default)
///       var count: Int = 0        // optional (has default)
///       var note: String?         // nullable + optional
///     }
///
/// The JS key is always the property name. Requiredness is inferred from the declaration:
/// a default value makes a property optional (the default applies when the source omits it),
/// an optional type makes it nullable and optional, and a non-optional property without a
/// default is required (the factories throw when the source omits it).
///
/// `decode(_:in:)` and `encode(_:in:)` name each property with a `JavaScriptPropNameID` that each runtime
/// creates once. The names are held by the nested `_PropNames` class, which each runtime caches under one
/// key. A record that is generic or nested in a generic type uses string names, since a generic type can't
/// have static stored properties. The macro can't tell that an extension extends a generic type, so a
/// record declared in one doesn't compile.
///
/// Properties convert through `JavaScriptDecodable.decode` / `JavaScriptEncodable.encode`
/// (`decode(_:in:)` / `encode(_:in:)`), spelled with `public` symbols so the synthesized code compiles
/// inside user modules without any internal core symbols. Every property type must conform to
/// `JavaScriptDecodable & JavaScriptEncodable`, which the conformance assertion checks.
///
/// A property whose type mentions `Any` (`Any?`, `[String: Any]?`, `[String: [Any]]`, …) can't conform to
/// the JS codable protocols, so it isn't asserted. It converts through the `JavaScriptValue` free-form
/// methods instead: `decodeAny`/`decodeAnyArray`/`decodeAnyDictionary` and the matching `encodeAny…` for
/// `Any`, `[Any]` and `[String: Any]` (optional or not), and the generic `decodeAny(_:as:in:)` /
/// `encodeAny(_:in:)` for any other type.
///
/// A record class must be `final` and have no inheritance clause. The synthesized factories construct
/// `Self` through the memberwise init, which only a final class can do without a `required` init, and
/// the macro can't tell a superclass from a protocol in the clause, so protocol conformances go in an
/// extension.
public struct RecordMacro: MemberMacro, ExtensionMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    let record = try validatedRecord(of: declaration)
    let properties = record.properties
    let cachesPropNames = !properties.isEmpty && !isInGenericContext(declaration, context: context)
    let shadowingNames = declaredValueAndFunctionMemberNames(in: declaration)

    var members: [DeclSyntax] = []

    // A single never-called member that makes the compiler verify each property type converts both
    // ways (the JS-value paths call `decode`/`encode`). Each property keeps its own named assertion
    // inside, so the compiler's conformance diagnostic names the offending property (see
    // `typeConformanceAssertions`). Emitted first so that, for a non-conforming type, this clear
    // "requires that '...' conform to '...'" error is reported ahead of the noisier "no member 'decode'"
    // errors from the conversion code below.
    let assertions = properties.map { property in
      ConformanceAssertion(name: property.name, types: property.freeForm == nil ? [property.type] : [])
    }
    if let assertionMember = typeConformanceAssertions(
      for: assertions,
      constraint: javaScriptCodableProtocolName,
      shadowingNames: shadowingNames
    ) {
      members.append(assertionMember)
    }

    if record.synthesizesDefaultInit, let defaultInit = defaultInit(properties: properties) {
      members.append(defaultInit)
    }
    if record.synthesizesMemberwiseInit {
      members.append(memberwiseInit(properties: properties))
    }
    members.append(fromJSObjectFactory())
    members.append(fromDictionaryFactory(shadowingNames: shadowingNames))
    members.append(toDictionaryMethod(properties: properties))
    members.append(toObjectMethod())
    if cachesPropNames {
      members.append(propNamesClass(properties: properties))
    }
    members.append(
      contentsOf: javaScriptCodableWitnesses(
        properties: properties,
        typeName: record.typeName,
        cachesPropNames: cachesPropNames,
        shadowingNames: shadowingNames
      )
    )
    return members
  }

  /// Auto-conforms the type to `Record`, whose requirements are the members synthesized above (`init()`,
  /// the two `from(_:)` factories, and the `toDictionary`/`toObject` write side), overriding `Record`'s
  /// reflection-based defaults.
  ///
  /// The conformance is skipped when the type already declares it or when member validation fails, so
  /// an invalid declaration does not pile conformance errors on top of the macro's own diagnostics.
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    guard (try? validatedRecord(of: declaration)) != nil else {
      return []
    }
    guard protocols.contains(where: { baseIdentifier(of: $0) == "Record" }),
      !inheritsProtocol(named: "Record", in: declaration)
    else {
      return []
    }

    // `nonisolated` keeps the conformance usable on the JavaScript thread when the module builds with a
    // default isolation, which would otherwise isolate it to the main actor.
    let ext: DeclSyntax = """
      extension \(type.trimmed): nonisolated Record {}
      """
    guard let extDecl = ext.as(ExtensionDeclSyntax.self) else {
      return []
    }
    return [extDecl]
  }
}

// MARK: - Property model

/// A validated `@Record` declaration: its type name, discovered properties, and which initializers
/// the macro needs to synthesize.
private struct ValidatedRecord {
  let typeName: String
  let properties: [RecordProperty]
  let synthesizesDefaultInit: Bool
  let synthesizesMemberwiseInit: Bool
}

/// Validates a `@Record` declaration for both the member and extension roles.
private func validatedRecord(of declaration: some DeclGroupSyntax) throws -> ValidatedRecord {
  let typeName: String
  if let structDecl = declaration.as(StructDeclSyntax.self) {
    typeName = structDecl.name.text
  } else if let classDecl = declaration.as(ClassDeclSyntax.self) {
    typeName = classDecl.name.text
  } else {
    throw MacroExpansionErrorMessage("@Record can only be applied to a struct or class")
  }
  let classDiagnostics = unsupportedClassDiagnostics(of: declaration)
  guard classDiagnostics.isEmpty else {
    throw DiagnosticsError(diagnostics: classDiagnostics)
  }

  let properties = try recordProperties(of: declaration)

  // The user may hand-write any of the initializers the macro would otherwise synthesize. Emitting
  // a duplicate is a hard "invalid redeclaration" error, so skip anything already declared with a
  // matching synchronous, non-failable, non-throwing signature (matching both parameter labels and
  // normalized parameter types, so overloads with different parameter types or `async` stay free to
  // coexist). A failable or throwing initializer matching `init()` or the memberwise signature can't
  // satisfy `Record` or be called by `decode` and is diagnosed directly.
  let existingInits = analyzeInitializers(of: declaration, properties: properties)
  if !existingInits.diagnostics.isEmpty {
    throw DiagnosticsError(diagnostics: existingInits.diagnostics)
  }
  let synthesizesDefaultInit = !existingInits.hasUsableDefaultInit
  let synthesizesMemberwiseInit = !existingInits.hasUsableMemberwiseInit
  let synthesizesNonTrappingDefaultInit =
    synthesizesDefaultInit && !properties.isEmpty && !properties.contains(where: { $0.isRequired })
  if synthesizesMemberwiseInit || synthesizesNonTrappingDefaultInit {
    let diagnostics = unsetPrivatePropertyDiagnostics(of: declaration)
    guard diagnostics.isEmpty else {
      throw DiagnosticsError(diagnostics: diagnostics)
    }
  }

  return ValidatedRecord(
    typeName: typeName,
    properties: properties,
    synthesizesDefaultInit: synthesizesDefaultInit,
    synthesizesMemberwiseInit: synthesizesMemberwiseInit
  )
}

/// A single record property discovered on the type, paired with everything the synthesized
/// conversions need: its property name, its written type, and how the source may omit it.
private struct RecordProperty {
  /// The property name as written, backticks included for an escaped name (`` `default` ``), since
  /// every identifier position in the generated code needs them.
  let name: String
  /// The property's declared type, verbatim (e.g. `String`, `Int`, `String?`). Used to build the
  /// memberwise-init parameter and as the receiver of the per-property `decode`/`encode` conversions.
  let type: String
  /// The canonicalized type key for matching author-declared memberwise initializers.
  let canonicalType: String
  /// The default-value expression syntax, or `nil` when the property has none.
  let defaultValueExpr: ExprSyntax?
  /// True when the property's type is optional (`T?` / `T!` / `Optional<T>`).
  let isOptional: Bool
  /// True when Swift gives this stored property an implicit `nil` default (only `var` with `T?` or
  /// `T!` sugar; `let` optionals and `Optional<T>` get no implicit default).
  let hasImplicitNilDefault: Bool
  /// How the property converts when its type mentions `Any`, or `nil` for every other type.
  let freeForm: FreeFormConversion?

  /// The default-value expression verbatim (`0`, `""`, `[]`), or `nil` when the property has none.
  /// Inlined into the factories' omitted-property branch so the synthesized code never needs a
  /// throwaway `Self()` to recover defaults.
  var defaultValue: String? {
    return defaultValueExpr?.trimmedDescription
  }

  /// True when the property declares a default value (`var x: T = …`).
  var hasDefault: Bool {
    return defaultValue != nil
  }

  /// Required properties must be present in the source; omission throws.
  var isRequired: Bool {
    return !hasDefault && !isOptional
  }

  /// The key the property reads from and writes to, in both the JS object and the dictionary: the
  /// name without escaping backticks.
  var key: String {
    return withoutBackticks(name)
  }
}

/// Discovers the record's properties: every stored `var`/`let` binding that is not `static`,
/// `private`, `fileprivate`, `lazy`, or computed. Each property must declare an explicit type
/// annotation, since the synthesized conversions name the type (e.g. `Type.decode(…)`).
private func recordProperties(
  of declaration: some DeclGroupSyntax
) throws -> [RecordProperty] {
  // `@Field` is the v1 property wrapper and has no meaning here: every stored property is a record
  // property now. Left in place it would wrap the value in `Field<T>` (backing storage `_name`), so
  // the synthesized conversions would be generated against the wrong type. Flag every one rather
  // than emit broken code, all at once, so a `@Field` without a fix-it doesn't hide the fix-its of
  // the others.
  let fieldDiagnostics = declaration.memberBlock.members.compactMap { member -> Diagnostic? in
    guard let varDecl = member.decl.as(VariableDeclSyntax.self),
      !isExcludedByModifier(varDecl.modifiers, excludePrivateSet: false),
      let fieldAttribute = varDecl.attributes.firstAttribute(named: "Field")
    else {
      return nil
    }
    return fieldAttributeDiagnostic(for: fieldAttribute, on: varDecl, in: .record)
  }
  if !fieldDiagnostics.isEmpty {
    throw DiagnosticsError(diagnostics: fieldDiagnostics)
  }

  var properties: [RecordProperty] = []

  for member in declaration.memberBlock.members {
    guard let varDecl = member.decl.as(VariableDeclSyntax.self) else {
      continue
    }
    if isExcludedByModifier(varDecl.modifiers, excludePrivateSet: false) {
      continue
    }
    let isVar = varDecl.bindingSpecifier.tokenKind == .keyword(.var)
    for binding in varDecl.bindings {
      // Computed properties (such as `{ get }` or `{ get set }`) have no storage; stored properties
      // with `willSet`/`didSet` observers still have storage and are record fields.
      guard isStoredBinding(binding) else {
        continue
      }
      guard let ident = binding.pattern.as(IdentifierPatternSyntax.self) else {
        if binding.pattern.is(TuplePatternSyntax.self) {
          throw MacroExpansionErrorMessage(
            "@Record does not support tuple-destructuring properties. Declare each property separately"
          )
        }
        continue
      }
      // The memberwise init sets every property, and a `let` with a default value can't be set again.
      if varDecl.bindingSpecifier.tokenKind == .keyword(.let), binding.initializer != nil {
        throw DiagnosticsError(diagnostics: [letWithDefaultDiagnostic(for: varDecl, name: ident.identifier.text)])
      }
      // Prefer the explicit annotation (including one shared across comma-separated uninitialized
      // bindings such as `var a, b: Int`). When it's omitted, recover the type from a literal
      // default (Swift's own default-literal type), covering the common `var name = "foo"` case.
      let annotatedType = resolvedTypeAnnotation(of: binding, in: varDecl)?.type
      let inferredType =
        annotatedType?.trimmedDescription
        ?? binding.initializer.flatMap { inferredLiteralType(of: $0.value) }
      guard let type = inferredType else {
        throw MacroExpansionErrorMessage(
          "@Record properties must declare an explicit type: '\(ident.identifier.text)' has none"
        )
      }
      // `()` / `Void` has no value to convert and can't appear in decode/encode expression position.
      if let annotatedType, isVoidTypeSyntax(annotatedType) {
        throw DiagnosticsError(diagnostics: [
          Diagnostic(
            node: annotatedType,
            message: RecordDiagnosticMessage(
              "@Record property '\(ident.identifier.text)' can't be typed '\(type)': 'Void' has no value to convert to or from JavaScript",
              id: "record-void-property"
            )
          )
        ])
      }
      // A closure has no `decode`, `encode` or dynamic type, and the record converts every property both
      // ways. A JavaScript function decodes into a native closure only as a `@JS` argument; a native
      // closure can't be encoded.
      if let functionType = annotatedType.flatMap(firstFunctionType(in:)) {
        throw DiagnosticsError(diagnostics: [
          Diagnostic(
            node: functionType,
            message: RecordDiagnosticMessage(
              "@Record property '\(ident.identifier.text)' can't hold a closure: a record property is also encoded to JavaScript, and a native closure can't be encoded",
              id: "record-closure-property"
            )
          )
        ])
      }
      let freeForm = try annotatedType.flatMap { annotatedType -> FreeFormConversion? in
        guard mentionsFreeFormAny(annotatedType) else {
          return nil
        }
        guard isConvertibleFreeFormType(annotatedType) else {
          throw MacroExpansionErrorMessage(
            "@Record property '\(ident.identifier.text)' can't be typed '\(type)', because a type holding Any converts to and from JavaScript only when it's built from Any, arrays, String-keyed dictionaries and optionals. Use one of those shapes, such as [String: Any], or JavaScriptValue to keep the JavaScript value unconverted"
          )
        }
        return FreeFormConversion(type: annotatedType)
      }
      let canonicalType =
        annotatedType.map(canonicalTypeKey) ?? canonicalTypeKey(TypeSyntax(stringLiteral: type))
      properties.append(
        RecordProperty(
          name: ident.identifier.text,
          type: type,
          canonicalType: canonicalType,
          defaultValueExpr: binding.initializer?.value,
          isOptional: annotatedType.map(isOptionalType) ?? false,
          hasImplicitNilDefault: isVar && (annotatedType.map(hasImplicitNilDefault) ?? false),
          freeForm: freeForm
        )
      )
    }
  }
  return properties
}

// MARK: - Synthesized members

/// The parameterless `init()` required by the `Record` protocol. Nothing in the synthesized code uses
/// it — the factories construct through the memberwise init with defaults inlined — so it's purely a
/// conformance witness. Swift only synthesizes an implicit `init()` for a type that declares no other
/// initializer, but the macro always emits a memberwise `init(…)`, which suppresses it, so the macro
/// must supply `init()` itself.
///
/// When no property is required, every stored property with a written default or an implicit `nil`
/// initializes from its own declaration, and optional properties without one (`let x: T?` or
/// `var x: Optional<T>`) are initialized to `nil` explicitly. When a property is required there's no
/// value to give it, so the body traps: this `init()` is never reached (the `from(...)` factories don't
/// call it), it exists only to satisfy the requirement.
///
/// Not emitted when there are no properties at all, where the memberwise init already is `init()`.
private func defaultInit(properties: [RecordProperty]) -> DeclSyntax? {
  if properties.isEmpty {
    return nil
  }
  if properties.contains(where: { $0.isRequired }) {
    return """
      nonisolated public init() {
      fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
      }
      """
  }
  let nilAssignments =
    properties
    .filter { !$0.hasDefault && !$0.hasImplicitNilDefault }
    .map { "  self.\($0.name) = nil" }
  if nilAssignments.isEmpty {
    return """
      nonisolated public init() {
      }
      """
  }
  let body = nilAssignments.joined(separator: "\n")
  return """
    nonisolated public init() {
    \(raw: body)
    }
    """
}

/// Explicit memberwise initializer over the discovered properties, in declaration order. The factories
/// call this as the single construction point. Optional properties without an explicit default default
/// to `nil` for ergonomics; properties with a declared default (optional or not) omit the parameter
/// default here so non-public default expressions don't violate Swift's visibility rules on `public
/// init(...)`, while the factories evaluate each declared default inside `decode(_:in:)`.
private func memberwiseInit(properties: [RecordProperty]) -> DeclSyntax {
  let params = properties.map { property -> String in
    if property.isOptional && !property.hasDefault {
      return "\(property.name): \(property.type) = nil"
    }
    return "\(property.name): \(property.type)"
  }
  let assignments = properties.map { "  self.\($0.name) = \($0.name)" }.joined(separator: "\n")
  let signature = params.joined(separator: ", ")

  return """
    nonisolated public init(\(raw: signature)) {
    \(raw: assignments)
    }
    """
}

/// `from(object:appContext:)`, which forwards to the record's own unowned `decode(_:in:)` witness (see
/// `javaScriptCodableWitnesses`), where the property reads are.
private func fromJSObjectFactory() -> DeclSyntax {
  // The record declares only the unowned `decode`, so the call lends the value unowned. With an owning
  // value it would reach an owning `decode` default, and `Record`'s converts through this factory.
  return """
    @JavaScriptActor
    public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
      let runtime = try appContext.runtime
      return try object.asValue().withUnownedValue(in: runtime) { unownedValue in
        return try decode(unownedValue, in: runtime)
      }
    }
    """
}

/// `from(dictionary:appContext:)`, a `Record` requirement. A record converts only from JavaScript values,
/// through `decode(_:in:)`, so it throws. Converting each property from a native `Any` would need the
/// dynamic types of the 1.0 conversion API. When the type declares a member named `String`, uses
/// string interpolation instead of `String(describing:)` so the member doesn't shadow `Swift.String`.
private func fromDictionaryFactory(shadowingNames: Set<String>) -> DeclSyntax {
  let typeDescription = shadowingNames.contains("String") ? "\"\\(Self.self)\"" : "String(describing: Self.self)"
  return """
    nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
      throw RecordDictionaryConversionException(\(raw: typeDescription))
    }
    """
}

/// Synthesized parameter and local variable names for `decode(_:in:)`, disambiguated against any
/// identifiers referenced in the record's default-value expressions so no local or parameter shadows
/// a symbol a default expression refers to.
private struct DecodeLocalNames {
  let value: String
  let runtime: String
  let object: String
  let propNames: String
  let fields: [String]
  let jsValues: [String]
  let reserved: Set<String>

  init(properties: [RecordProperty]) {
    var reserved = Set(properties.compactMap(\.defaultValueExpr).flatMap(identifierNames(in:)))
    func pick(_ base: String) -> String {
      let chosen = unusedName(base, in: reserved)
      reserved.insert(withoutBackticks(chosen))
      return chosen
    }
    self.value = pick("value")
    self.runtime = pick("runtime")
    self.object = pick("object")
    self.propNames = pick("_propNames")
    var fields: [String] = []
    var jsValues: [String] = []
    for (index, property) in properties.enumerated() {
      fields.append(pick("field\(index)"))
      jsValues.append(pick(derivedIdentifier(from: property.name, suffix: "JSValue")))
    }
    self.fields = fields
    self.jsValues = jsValues
    self.reserved = reserved
  }
}

/// Builds a factory body: per-property reads into locals, then a single call to the synthesized
/// memberwise init. Each property's declared default expression is captured at parse time and inlined
/// directly into the omitted-property branch (see the read-line builders), so the factory needs neither
/// a throwaway `Self()` nor the record's `init()`.
private func factoryBody(properties: [RecordProperty], fieldLocals: [String], readLines: [String]) -> String {
  var lines: [String] = []
  lines.append(contentsOf: readLines)
  let initArgs = properties.enumerated().map { "\(argumentLabel(for: $1.name)): \(fieldLocals[$0])" }.joined(
    separator: ", "
  )
  lines.append("  return Self(\(initArgs))")
  return lines.joined(separator: "\n")
}

/// Per-property read statements, each producing a `let <field>` from the property of the JS object.
/// The property is lent to a closure as a `JavaScriptUnownedValue` and decoded there the same way as
/// a `@JS` argument (see `decodeCall`), so the read doesn't allocate a `JavaScriptValue`. Only the
/// generic free-form decode copies the value into one.
private func jsObjectReadLines(
  properties: [RecordProperty],
  cachesPropNames: Bool,
  names: DecodeLocalNames,
  shadowingNames: Set<String>
) -> [String] {
  var lines: [String] = []
  for (index, property) in properties.enumerated() {
    let valueVar = names.jsValues[index]
    var closureReserved = shadowingNames.union(names.reserved)
    var aliasesByType: [String: String] = [:]
    var aliasLines: [String] = []
    func alias(for type: String) -> String {
      let spelled = expressionType(type)
      if let existing = aliasesByType[spelled] {
        return existing
      }
      let chosen = unusedName("_FieldType", in: closureReserved)
      closureReserved.insert(chosen)
      aliasesByType[spelled] = chosen
      aliasLines.append("    typealias \(chosen) = \(spelled)")
      return chosen
    }

    let decode: String
    switch property.freeForm {
    case .shape:
      decode = "try \(decodeCall(property.type, freeForm: property.freeForm, from: valueVar, in: names.runtime))"
    case .generic:
      let decodeType =
        !typeIdentifierTokens(in: [property.type]).isDisjoint(with: shadowingNames)
        ? alias(for: property.type)
        : property.type
      decode = "try \(decodeCall(decodeType, freeForm: property.freeForm, from: valueVar, in: names.runtime))"
    case nil:
      if let tuple = tupleConversion(of: property.type) {
        let aliased = tuple.aliasingShadowedTypes(in: shadowingNames, usage: .decode) { alias(for: $0) }
        decode = "try \(aliased.decodeExpression(of: valueVar, in: names.runtime))"
      } else {
        let decodeType =
          !typeIdentifierTokens(in: [property.type]).isDisjoint(with: shadowingNames)
          ? alias(for: property.type)
          : property.type
        decode = "try \(decodeCall(decodeType, freeForm: nil, from: valueVar, in: names.runtime))"
      }
    }

    let propName = propNameArgument(for: property, at: index, cached: cachesPropNames, propNamesLocal: names.propNames)
    lines.append("  let \(names.fields[index]) = try \(names.object).withUnownedProperty(\(propName)) { \(valueVar) in")
    lines.append(contentsOf: aliasLines)
    if property.isRequired {
      lines.append("    guard !\(valueVar).isUndefined() else {")
      lines.append("      throw RecordPropertyRequiredException(\(swiftStringLiteral(property.key)))")
      lines.append("    }")
      lines.append("    return \(decode)")
    } else if let defaultValue = property.defaultValue {
      lines.append("    return \(valueVar).isUndefined() ? \(defaultValue) : \(decode)")
    } else {
      // Optional without an explicit default: `Optional.decode` (and the free-form decodes of optional
      // shapes) already map `undefined` and `null` to `nil`, so the read is a plain decode.
      lines.append("    return \(decode)")
    }
    lines.append("  }")
  }
  return lines
}

/// `toDictionary(appContext:)`, which puts each property into a `[String: Any]` as it is.
private func toDictionaryMethod(properties: [RecordProperty]) -> DeclSyntax {
  var lines = ["  var dictionary: [String: Any] = [:]"]
  for property in properties {
    lines.append("  dictionary[\(swiftStringLiteral(property.key))] = self.\(property.name)")
  }
  lines.append("  return dictionary")
  return """
    nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
    \(raw: lines.joined(separator: "\n"))
    }
    """
}

/// `toObject(appContext:)`, which forwards to the record's own `encode(_:in:)` witness (see
/// `javaScriptCodableWitnesses`), where the property writes are.
private func toObjectMethod() -> DeclSyntax {
  return """
    @JavaScriptActor
    public func toObject(appContext: AppContext) throws -> JavaScriptObject {
      return try Self.encode(self, in: appContext.runtime).asObject()
    }
    """
}

/// The record's own `JavaScriptDecodable` and `JavaScriptEncodable` witnesses, which convert in the
/// runtime they're given. Without them the record would convert through `Record`'s default witnesses,
/// which recover the app context from the runtime and convert in the app context's runtime.
///
/// `decode` reads each property off the JS object into a local, then constructs the record through the
/// memberwise init. Required properties throw when undefined; defaulted properties fall back to the
/// property's declared default (inlined) when undefined; optional properties become `nil` when
/// undefined/null. It's the unowned overload: an owning value decodes through `JavaScriptDecodable`'s
/// default, which forwards to it. `encode` builds the JS object, writing each property. Its parameter
/// names the type, because a class can't take `Self` as a parameter type. `encode(_:into:in:)` builds
/// the same object and moves it into the slot (an array element, an argument or a result), with no
/// `JavaScriptValue` in between.
private func javaScriptCodableWitnesses(
  properties: [RecordProperty],
  typeName: String,
  cachesPropNames: Bool,
  shadowingNames: Set<String>
) -> [DeclSyntax] {
  let decodeNames = DecodeLocalNames(properties: properties)
  // An empty record still decodes only from an object, but has no property to read off it.
  let objectLine =
    properties.isEmpty
    ? "  _ = try \(decodeNames.value).asObject(in: \(decodeNames.runtime))"
    : "  let \(decodeNames.object) = try \(decodeNames.value).asObject(in: \(decodeNames.runtime))"
  let decodeLookupLines =
    cachesPropNames ? propNamesLookupLines(propNamesLocal: decodeNames.propNames, runtime: decodeNames.runtime) : []
  let readLines =
    decodeLookupLines
    + jsObjectReadLines(
      properties: properties,
      cachesPropNames: cachesPropNames,
      names: decodeNames,
      shadowingNames: shadowingNames
    )
  let decodeBody =
    objectLine + "\n" + factoryBody(properties: properties, fieldLocals: decodeNames.fields, readLines: readLines)
  let encodeLookupLines = cachesPropNames ? propNamesLookupLines() : []
  let writeResult = objectWriteLines(
    properties: properties,
    of: "value",
    cachesPropNames: cachesPropNames,
    shadowingNames: shadowingNames
  )
  let objectLines =
    writeResult.aliasLines
    + ["  let object = runtime.createObject()"]
    + encodeLookupLines
    + writeResult.writeLines
  let encodeLines = objectLines + ["  return object.takeValue()"]
  let encodeIntoSlotLines = objectLines + ["  slot.emplace(object)"]
  return [
    """
    @JavaScriptActor
    public static func decode(_ \(raw: decodeNames.value): borrowing JavaScriptUnownedValue, in \(raw: decodeNames.runtime): borrowing JavaScriptRuntime) throws -> Self {
    \(raw: decodeBody)
    }
    """,
    """
    @JavaScriptActor
    public static func encode(_ value: \(raw: typeName), in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
    \(raw: encodeLines.joined(separator: "\n"))
    }
    """,
    """
    @JavaScriptActor
    public static func encode(
      _ value: \(raw: typeName),
      into slot: borrowing JavaScriptValue.Slot,
      in runtime: borrowing JavaScriptRuntime
    ) throws {
    \(raw: encodeIntoSlotLines.joined(separator: "\n"))
    }
    """,
  ]
}

/// The statements that write each property of `record` (`self` or the `encode` parameter) into the
/// `object` local. A property is encoded straight into the engine value that `setProperty` writes, through
/// `JavaScriptEncodable.encode(_:into:in:)`, so a number, a boolean or a string never becomes a
/// `JavaScriptValue`. A free-form property goes through the matching `JavaScriptValue` free-form method.
private func objectWriteLines(
  properties: [RecordProperty],
  of record: String,
  cachesPropNames: Bool,
  shadowingNames: Set<String>
) -> (aliasLines: [String], writeLines: [String]) {
  var reserved = shadowingNames
  var aliasesByType: [String: String] = [:]
  var aliasLines: [String] = []
  func alias(for type: String) -> String {
    let spelled = expressionType(type)
    if let existing = aliasesByType[spelled] {
      return existing
    }
    let chosen = unusedName("_FieldType", in: reserved)
    reserved.insert(chosen)
    aliasesByType[spelled] = chosen
    aliasLines.append("  typealias \(chosen) = \(spelled)")
    return chosen
  }

  let writeLines = properties.enumerated().map { index, property -> String in
    let value = "\(record).\(property.name)"
    let encode: String
    switch property.freeForm {
    case .shape(_, let encodeMethod, let isOptional, _):
      encode =
        isOptional
        ? "\(value) == nil ? .null() : try JavaScriptValue.\(encodeMethod)(\(value)!, in: runtime)"
        : "try JavaScriptValue.\(encodeMethod)(\(value), in: runtime)"
    case .generic:
      // The explicit `as Any` keeps an optional property from warning about its implicit coercion.
      encode = "try JavaScriptValue.encodeAny(\(value) as Any, in: runtime)"
    case nil:
      let propName = propNameArgument(for: property, at: index, cached: cachesPropNames)
      // A type that holds a tuple has no `encode(_:into:in:)`, so the tuple methods encode it into the
      // property's slot.
      if let tuple = tupleConversion(of: property.type) {
        let aliased = tuple.aliasingShadowedTypes(in: shadowingNames, usage: .encode) { alias(for: $0) }
        return
          "  try object.setProperty(\(propName)) { slot, runtime in try \(aliased.encodeCall(of: value, into: "slot")) }"
      }
      return "  try object.setProperty(\(propName), encoding: \(value))"
    }
    let propName = propNameArgument(for: property, at: index, cached: cachesPropNames)
    return "  object.setProperty(\(propName), value: \(encode))"
  }
  return (aliasLines, writeLines)
}

/// The name of the nested class that holds the property names (see `propNamesClass`).
private let propNamesTypeName = "_PropNames"

/// A nested class that holds the `JavaScriptPropNameID` of each property, `_name<index>` for the property
/// at `index`, and the runtime cache key for its instances. Each runtime creates one instance, so the
/// whole record takes one cache key.
private func propNamesClass(properties: [RecordProperty]) -> DeclSyntax {
  let storedProperties = properties.indices.map { index in
    "  let \(propNameMember(index)): JavaScriptPropNameID"
  }
  let assignments = properties.enumerated().map { index, property in
    "    self.\(propNameMember(index)) = JavaScriptPropNameID(runtime, string: \(swiftStringLiteral(property.key)))"
  }
  return """
    nonisolated private final class \(raw: propNamesTypeName) {
      static let _key = JavaScriptRuntime.Cache.Key<\(raw: propNamesTypeName)>()

    \(raw: storedProperties.joined(separator: "\n"))

      init(_ runtime: borrowing JavaScriptRuntime) {
    \(raw: assignments.joined(separator: "\n"))
      }
    }
    """
}

private func propNameMember(_ index: Int) -> String {
  return "_name\(index)"
}

/// The statements that get the record's property names from the runtime cache into `propNamesLocal`,
/// at the start of `decode` and `encode`.
private func propNamesLookupLines(
  propNamesLocal: String = "_propNames",
  runtime: String = "runtime"
) -> [String] {
  return [
    "  let \(propNamesLocal) = \(runtime).cached(\(propNamesTypeName)._key) {",
    "    return \(propNamesTypeName)(\(runtime))",
    "  }",
  ]
}

/// The first argument of the `withUnownedProperty` and `setProperty` calls for the property at `index`:
/// its name from `propNamesLocal`, or the key as a string literal when the record can't hold the cache key.
private func propNameArgument(
  for property: RecordProperty,
  at index: Int,
  cached: Bool,
  propNamesLocal: String = "_propNames"
) -> String {
  return cached ? "\(propNamesLocal).\(propNameMember(index))" : swiftStringLiteral(property.key)
}

/// True when the record or a type that encloses it is generic. Swift doesn't support static stored
/// properties in generic types, so the record can't hold the cache key.
private func isInGenericContext(_ declaration: some DeclGroupSyntax, context: some MacroExpansionContext) -> Bool {
  // The lexical context of a member macro usually starts with the type it's attached to, but the
  // declaration is checked on its own too.
  return ([Syntax(declaration)] + context.lexicalContext).contains { node in
    return node.asProtocol(WithGenericParametersSyntax.self)?.genericParameterClause != nil
  }
}

// MARK: - Helpers

private struct ExistingInitializers {
  var hasUsableDefaultInit = false
  var hasUsableMemberwiseInit = false
  var diagnostics: [Diagnostic] = []
}

/// Inspects author-declared initializers on `declaration` (including inside `#if` clauses) to decide
/// whether the macro should skip synthesizing `init()` or the memberwise `init(...)`, and flags any
/// failable or throwing initializer whose signature collides with either synthesized initializer.
/// Generic and `async` initializers are distinct overloads and do not suppress synthesis.
private func analyzeInitializers(
  of declaration: some DeclGroupSyntax,
  properties: [RecordProperty]
) -> ExistingInitializers {
  var result = ExistingInitializers()
  for member in flattenedMembers(declaration.memberBlock.members) {
    guard let initDecl = member.decl.as(InitializerDeclSyntax.self),
      initDecl.genericParameterClause == nil,
      initDecl.signature.effectSpecifiers?.asyncSpecifier == nil
    else {
      continue
    }
    let rawParameters = initDecl.signature.parameterClause.parameters
    guard !rawParameters.contains(where: { $0.ellipsis != nil }) else {
      continue
    }
    let parameters = rawParameters.map { parameter -> (label: String?, type: String) in
      let label: String? =
        parameter.firstName.tokenKind == .wildcard ? nil : withoutBackticks(parameter.firstName.text)
      let specified = SpecifiedType(parameter.type)
      let normalizedType = specified.unsupportedSpecifier == nil ? specified.type : parameter.type
      return (label, canonicalTypeKey(normalizedType))
    }
    let isFailable = initDecl.optionalMark != nil
    let isThrowing = ThrowingKind(initDecl.signature.effectSpecifiers?.throwsClause) != .none
    let matchesDefault = parameters.isEmpty
    let matchesMemberwise =
      parameters.count == properties.count
      && zip(parameters, properties).allSatisfy { param, prop in
        param.label == prop.key && param.type == prop.canonicalType
      }

    if matchesDefault {
      if isFailable || isThrowing {
        result.diagnostics.append(
          Diagnostic(
            node: Syntax(initDecl.optionalMark) ?? Syntax(initDecl.signature.effectSpecifiers?.throwsClause)
              ?? Syntax(initDecl.initKeyword),
            message: RecordDiagnosticMessage(
              "@Record needs a non-failable, non-throwing 'init()' to conform to 'Record'",
              id: "record-unusable-init"
            )
          )
        )
      } else {
        result.hasUsableDefaultInit = true
        if properties.isEmpty {
          result.hasUsableMemberwiseInit = true
        }
      }
      continue
    }

    if matchesMemberwise {
      if isFailable || isThrowing {
        result.diagnostics.append(
          Diagnostic(
            node: Syntax(initDecl.optionalMark) ?? Syntax(initDecl.signature.effectSpecifiers?.throwsClause)
              ?? Syntax(initDecl.initKeyword),
            message: RecordDiagnosticMessage(
              "@Record calls this initializer synchronously without 'try' when decoding from JavaScript, so it can't be failable or throwing",
              id: "record-unusable-init"
            )
          )
        )
      } else {
        result.hasUsableMemberwiseInit = true
      }
    }
  }
  return result
}

/// The errors for a class the macro can't synthesize a record for: one that isn't `final`, or one
/// with an inheritance clause. Empty for a struct and for a supported class.
private func unsupportedClassDiagnostics(of declaration: some DeclGroupSyntax) -> [Diagnostic] {
  guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
    return []
  }
  let name = classDecl.name.text
  var diagnostics: [Diagnostic] = []
  if !classDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.final) }) {
    // An `open` class can't also be `final`, so changing its access level is left to the author.
    let isOpen = classDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.open) })
    diagnostics.append(
      Diagnostic(
        node: classDecl.classKeyword,
        message: RecordDiagnosticMessage(
          "@Record class '\(name)' must be final, because the macro doesn't support subclasses of a record",
          id: "record-class-not-final"
        ),
        fixIts: isOpen ? [] : [markFinalFixIt(for: classDecl)]
      )
    )
  }
  if let inheritanceClause = classDecl.inheritanceClause {
    diagnostics.append(
      Diagnostic(
        node: inheritanceClause,
        message: RecordDiagnosticMessage(
          "@Record class '\(name)' can't have an inheritance clause: a record class can't have a superclass, and the macro can't tell a superclass from a protocol. Declare protocol conformances in an extension",
          id: "record-class-inheritance"
        )
      )
    )
  }
  return diagnostics
}

/// The errors for the `private` and `fileprivate` stored properties that the synthesized memberwise
/// initializer would leave without a value. Such a property isn't a record property, so the initializer
/// doesn't set it, and it needs a default value. An optional `var` starts as `nil`, so it needs none.
private func unsetPrivatePropertyDiagnostics(of declaration: some DeclGroupSyntax) -> [Diagnostic] {
  var diagnostics: [Diagnostic] = []
  for member in declaration.memberBlock.members {
    guard let varDecl = member.decl.as(VariableDeclSyntax.self),
      let access = varDecl.modifiers.first(where: {
        $0.detail == nil
          && ($0.name.tokenKind == .keyword(.private) || $0.name.tokenKind == .keyword(.fileprivate))
      }),
      !varDecl.modifiers.contains(where: {
        $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
          || $0.name.tokenKind == .keyword(.lazy)
      })
    else {
      continue
    }
    let isVar = varDecl.bindingSpecifier.tokenKind == .keyword(.var)
    for binding in varDecl.bindings where isStoredBinding(binding) && binding.initializer == nil {
      guard let ident = binding.pattern.as(IdentifierPatternSyntax.self),
        !(isVar && resolvedTypeAnnotation(of: binding, in: varDecl).map { hasImplicitNilDefault($0.type) } == true)
      else {
        continue
      }
      diagnostics.append(
        Diagnostic(
          node: ident,
          message: RecordDiagnosticMessage(
            "@Record leaves out the \(access.name.text) property '\(ident.identifier.text)', so the synthesized initializer doesn't set it. Give it a default value, or remove '\(access.name.text)' to make it a record property",
            id: "record-unset-private-property"
          )
        )
      )
    }
  }
  return diagnostics
}

/// The error for a `let` property with a default value, attached to the `let` keyword and carrying a
/// fix-it that replaces it with `var`. The default still applies when JavaScript omits the property.
private func letWithDefaultDiagnostic(for varDecl: VariableDeclSyntax, name: String) -> Diagnostic {
  let specifier = varDecl.bindingSpecifier
  let fixIt = FixIt(
    message: RecordFixItMessage("Replace 'let' with 'var'", id: "record-let-to-var"),
    changes: [
      .replace(oldNode: Syntax(specifier), newNode: Syntax(specifier.with(\.tokenKind, .keyword(.var))))
    ]
  )
  return Diagnostic(
    node: specifier,
    message: RecordDiagnosticMessage(
      "@Record property '\(name)' is a 'let' with a default value, so the synthesized initializer can't set it from JavaScript. Make it a 'var', and the default applies when JavaScript omits the property, or make it 'static' or 'private' to leave it out of the record",
      id: "record-let-with-default"
    ),
    fixIts: [fixIt]
  )
}

/// The fix-it for a record class that isn't `final`: add the modifier right before `class`.
private func markFinalFixIt(for classDecl: ClassDeclSyntax) -> FixIt {
  // The new modifier takes over the leading trivia of `class` (the line break after the attribute
  // when no other modifier comes first), so it lands where `class` started.
  let classKeyword = classDecl.classKeyword
  var modifiers = classDecl.modifiers
  modifiers.append(
    DeclModifierSyntax(name: .keyword(.final, leadingTrivia: classKeyword.leadingTrivia, trailingTrivia: .space))
  )
  let newDecl =
    classDecl
    .with(\.modifiers, modifiers)
    .with(\.classKeyword, classKeyword.with(\.leadingTrivia, []))
  return FixIt(
    message: RecordFixItMessage("Mark the class 'final'", id: "record-class-insert-final"),
    changes: [.replace(oldNode: Syntax(classDecl), newNode: Syntax(newDecl))]
  )
}

private struct RecordDiagnosticMessage: DiagnosticMessage {
  let message: String
  let diagnosticID: MessageID
  let severity: DiagnosticSeverity = .error

  init(_ message: String, id: String) {
    self.message = message
    self.diagnosticID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}

private struct RecordFixItMessage: FixItMessage {
  let message: String
  let fixItID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.fixItID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}
