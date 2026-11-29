import SwiftSyntax
import SwiftSyntaxBuilder

/// The protocol of the 1.0 dynamic-type API (`getDynamicType()`). `@Event` asserts payload types
/// against it.
internal let jsConvertibleProtocolName = "AnyArgument"

/// The constraint a `@JS` boundary type must satisfy, by direction: an argument (and a settable
/// property's incoming value) is decoded, so it must be `JavaScriptDecodable`; a return value (and a
/// property's outgoing value) is encoded, so it must be `JavaScriptEncodable`. Asserting each
/// direction on its own keeps a decode-only or encode-only type from being over-constrained, and
/// surfaces a missing conformance as a clear "requires that '…' conform to …" diagnostic on the
/// member instead of an opaque error inside the generated closure.
internal let javaScriptDecodableProtocolName = "JavaScriptDecodable"
internal let javaScriptEncodableProtocolName = "JavaScriptEncodable"

/// The constraint a `@Record` property type and a `@Union` case payload type must satisfy. A record
/// decodes and encodes each property, and a union decodes by trying each payload's `decode` and
/// encodes through the matching payload's `encode`, so both convert in both directions.
internal let javaScriptCodableProtocolName = "JavaScriptDecodable & JavaScriptEncodable"

/// The protocol a type must conform to for `self.emit(event:…)` to resolve; core conforms
/// `BaseModule` and `SharedObject` to it. Asserted by `@Event` so attaching it to a type that can't
/// emit fails with a conformance diagnostic instead of an opaque "no member 'emit'" error.
internal let eventEmitterProtocolName = "EventEmitter"

/// Types we never assert because they're statically known to conform: the JS primitives. Asserting
/// them would only add noise to the expansion. `isKnownConforming` extends this to the containers built
/// from them.
private let knownConformingPrimitives: Set<String> = ["Bool", "Int", "Double", "String"]

/// One member's worth of conformance assertion: a name (the member it stands for) and the declared
/// types crossing the JS boundary for it. The name surfaces verbatim in the compiler's conformance
/// diagnostic ("local function '<name>' requires that '<Type>' conform to …"), so it identifies the
/// offending member in the error message on top of the location pointing at the user's declaration.
internal struct ConformanceAssertion {
  let name: String
  /// Declared types as written. Composed types (`[Int]`, `String?`, …) are kept verbatim — their
  /// conditional conformances transitively constrain the elements.
  let types: [String]
}

/// One type crossing the boundary for a member, as a parameter of the member's assertion helper: the
/// type as written, the protocol it must conform to for the direction it travels, and the argument label
/// it's passed under.
internal struct AssertedType {
  /// The argument label, or `nil` for an unlabeled parameter.
  let label: String?
  /// The type as written.
  let type: String
  /// `JavaScriptDecodable` for a type decoded from JavaScript, `JavaScriptEncodable` for one encoded to it.
  let constraint: String
}

/// A directional conformance-assertion peer for a `@JS` member: a never-called `private func` whose
/// body asserts that each argument type is `JavaScriptDecodable` and the return or getter type is
/// `JavaScriptEncodable`, matching how the generated binding converts each (decode on the way in,
/// encode on the way out). The body is a local helper named after the member, with one opaque metatype
/// parameter per asserted type, called once with every type's metatype (see
/// `memberConformanceAssertion`). Naming the helper after the member and its labels puts the member in
/// the compiler's diagnostic, and the per-parameter constraint reports the offending type against the
/// protocol for its direction.
///
/// Returns `nil` when every type is known to conform, so the caller emits no peer. `isStatic` mirrors a
/// `static`/`class` member so the peer sits in the right metatype context.
internal func directionalConformanceAssertion(name: String, types: [AssertedType], isStatic: Bool) -> DeclSyntax? {
  guard let assertion = memberConformanceAssertion(name: name, types: types) else {
    return nil
  }
  let staticKeyword = isStatic ? "static " : ""
  let peerName = derivedIdentifier(from: name, prefix: "_assertTypesConformance_")
  let allShadowing: Set<String> = [assertion.bareHelperName]
  var reservedNames = allShadowing
  var aliasCounter = 0
  let bodyLines = assertion.renderLines(
    shadowingNames: allShadowing,
    reservedNames: &reservedNames,
    aliasCounter: &aliasCounter
  )
  return """
    private \(raw: staticKeyword)func \(raw: peerName)() {
    \(raw: bodyLines.joined(separator: "\n"))
    }
    """
}

/// The local helper of a member's conformance assertion and its call, or `nil` when every type is known
/// to conform. The helper is named after the member and takes the labels of the types, so the
/// diagnostic reads like the member's signature, such as `local function 'move(_:by:returning:)'
/// requires that 'Point' conform to 'JavaScriptEncodable'`. A type that holds a tuple contributes the
/// types in it (see `distinctAssertableTypes`), under its label. Every parameter suppresses `Copyable`,
/// so a non-copyable boundary type such as `JavaScriptValue` can fill it.
internal func memberConformanceAssertion(name: String, types: [AssertedType]) -> MemberConformanceAssertion? {
  var seen: Set<String> = []
  var parameters: [AssertedType] = []
  for asserted in types {
    for type in distinctAssertableTypes([asserted.type], constraint: asserted.constraint) {
      let key = "\(asserted.label ?? "_") \(type) \(asserted.constraint)"
      if seen.insert(key).inserted {
        parameters.append(AssertedType(label: asserted.label, type: type, constraint: asserted.constraint))
      }
    }
  }
  guard !parameters.isEmpty else {
    return nil
  }
  let constraintIdentifiers = typeIdentifierTokens(in: parameters.map(\.constraint))
  let bareName = withoutBackticks(name)
  let helperName =
    constraintIdentifiers.contains(bareName)
    ? unusedName(derivedIdentifier(from: name, prefix: "_assert_"), in: constraintIdentifiers)
    : name
  let bareHelperName = withoutBackticks(helperName)
  let declared = parameters.map { parameter in
    let metatype = "(some \(parameter.constraint) & ~Copyable).Type"
    return parameter.label.map { "\($0) _: \(metatype)" } ?? "_: \(metatype)"
  }
  let labels = parameters.map { "\($0.label.map(argumentLabel(for:)) ?? "_"):" }.joined()
  return MemberConformanceAssertion(
    signature: "\(bareHelperName)(\(labels))",
    bareHelperName: bareHelperName,
    helperName: helperName,
    parameters: parameters,
    helper: "func \(helperName)(\(declared.joined(separator: ", "))) {}"
  )
}

/// One conformance-assertion peer covering several members' assertions at once, used by `@Record`
/// and `@Union`, which fold every member into a single `_assertTypesConformance()` rather than
/// emitting a peer per member. Each assertion keeps its own named nested helper, so the per-member
/// naming in the diagnostic is preserved even though they share one peer.
///
/// When an asserted type references an identifier that matches any declared member name (such as a
/// property `var URL: URL`, a case `case URL(URL)`, or a sibling `var Foundation: MyType` before
/// `Foundation.URL`), the type is bound through a local `typealias` (which resolves in type position,
/// immune to value/member/function shadowing) before taking `.self`.
///
/// Returns `nil` when no assertion has anything left to verify (all known to conform / empty), so the
/// caller emits nothing.
internal func typeConformanceAssertions(
  for assertions: [ConformanceAssertion],
  constraint: String,
  shadowingNames: Set<String> = []
) -> DeclSyntax? {
  let constraintIdentifiers = typeIdentifierTokens(in: [constraint])
  struct PreparedAssertion {
    let helperName: String
    let bareHelperName: String
    let distinctTypes: [String]
  }
  var prepared: [PreparedAssertion] = []
  var helperCounts: [String: Int] = [:]
  var allShadowing = shadowingNames
  for assertion in assertions {
    allShadowing.insert(withoutBackticks(assertion.name))
    let distinct = distinctAssertableTypes(assertion.types, constraint: constraint)
    guard !distinct.isEmpty else {
      continue
    }
    let bareName = withoutBackticks(assertion.name)
    let helperName =
      constraintIdentifiers.contains(bareName)
      ? unusedName(derivedIdentifier(from: assertion.name, prefix: "_assert_"), in: constraintIdentifiers)
      : assertion.name
    let bareHelperName = withoutBackticks(helperName)
    allShadowing.insert(bareHelperName)
    helperCounts[bareHelperName, default: 0] += 1
    prepared.append(
      PreparedAssertion(helperName: helperName, bareHelperName: bareHelperName, distinctTypes: distinct)
    )
  }
  guard !prepared.isEmpty else {
    return nil
  }

  var reservedNames = allShadowing
  var aliasIndex = 0
  var bodies: [String] = []
  for item in prepared {
    var lines = ["func \(item.helperName)(\(opaqueMetatypeParameter(constraint: constraint))) {}"]
    for type in item.distinctTypes {
      let typeTokens = typeIdentifierTokens(in: [type])
      if !typeTokens.isDisjoint(with: allShadowing) {
        while reservedNames.contains("_Type\(aliasIndex)") {
          aliasIndex += 1
        }
        let alias = "_Type\(aliasIndex)"
        aliasIndex += 1
        reservedNames.insert(alias)
        lines.append("typealias \(alias) = \(type)")
        lines.append("\(item.helperName)(\(alias).self)")
      } else {
        lines.append("\(item.helperName)(\(type).self)")
      }
    }
    if helperCounts[item.bareHelperName, default: 0] > 1 {
      bodies.append((["do {"] + lines.map { "  \($0)" } + ["}"]).joined(separator: "\n"))
    } else {
      bodies.append(lines.joined(separator: "\n"))
    }
  }
  return """
    private func _assertTypesConformance() {
    \(raw: bodies.joined(separator: "\n"))
    }
    """
}

/// Bare identifier tokens referenced inside a list of type or constraint spellings, used to avoid
/// member or local-function shadowing when referencing types in expression position.
internal func typeIdentifierTokens(in types: [String]) -> Set<String> {
  var names: Set<String> = []
  for type in types {
    for token in TypeSyntax(stringLiteral: type).tokens(viewMode: .sourceAccurate) {
      if case .identifier(let text) = token.tokenKind {
        names.insert(withoutBackticks(text))
      }
    }
  }
  return names
}

/// The type to assert against `constraint` for a boundary type as written, or `nil` when nothing needs
/// asserting: an exactly-free-form type (converted through the `JavaScriptValue` free-form methods) and
/// a type known to conform (see `isKnownConforming`) both return `nil`; everything else is unwrapped of
/// trailing optionals and asserted. Shared with `@Event`, where an *optional* free-form type
/// (`[String: Any]?`) is kept and asserted for a clean diagnostic. `@JS` leaves out every type that
/// mentions `Any` before it gets here.
internal func assertableBoundaryType(
  _ type: String,
  constraint: String,
  skipFreeForm: Bool = true
) -> String? {
  if skipFreeForm, isFreeFormBoundaryType(type) {
    return nil
  }
  guard !isKnownConforming(TypeSyntax(stringLiteral: type), setsConform: setsConform(to: constraint)) else {
    return nil
  }
  return unwrappedOptional(type)
}

/// True when `type` is known to conform without an assertion: a JS primitive, or an optional, array,
/// `String`-keyed dictionary or set of such a type, at any depth (`[[Int]]`, `[String: [Double]]?`,
/// `Set<String>`). Each of these containers conforms whenever its element does. A set counts only when
/// `setsConform` is true. Anything else, such as a dictionary with another key type, returns `false`.
private func isKnownConforming(_ type: TypeSyntax, setsConform: Bool) -> Bool {
  let type = withoutParentheses(type)
  if let identifier = type.as(IdentifierTypeSyntax.self), identifier.genericArgumentClause == nil {
    return knownConformingPrimitives.contains(identifier.name.text)
  }
  if let element = optionalWrappedType(type) ?? arrayElementType(type) ?? stringKeyedDictionaryValueType(type) {
    return isKnownConforming(element, setsConform: setsConform)
  }
  if setsConform, let element = setElementType(type) {
    return isKnownConforming(element, setsConform: setsConform)
  }
  return false
}

/// True when `Set` conforms to `constraint`. Core conforms it to the JS codable protocols but not to
/// `AnyArgument`.
private func setsConform(to constraint: String) -> Bool {
  return !constraint.split(separator: "&").contains { protocolName in
    protocolName.filter { !$0.isWhitespace } == jsConvertibleProtocolName
  }
}

/// An unlabeled parameter that takes the metatype of any type satisfying `constraint`, for an
/// assertion helper.
internal func opaqueMetatypeParameter(constraint: String) -> String {
  // A named generic parameter would shadow a generic parameter of the same name on an enclosing
  // type, which is an error. An opaque parameter declares no name.
  return "_: (some \(constraint)).Type"
}

/// The distinct types to assert against `constraint` from a list, mapping each through
/// `assertableBoundaryType` (which drops what needs no assertion) and deduping in first-seen order. A
/// type that holds a tuple converts element by element (see `TupleConversion`), so the types in it that
/// convert through their own `decode` / `encode` are asserted in its place.
internal func distinctAssertableTypes(
  _ types: [String],
  constraint: String,
  skipFreeForm: Bool = true
) -> [String] {
  var seen: Set<String> = []
  var distinct: [String] = []
  let assertable = types.flatMap { type in
    let elementTypes = tupleConversion(of: type)?.conformingTypes ?? [type]
    return elementTypes.compactMap { assertableBoundaryType($0, constraint: constraint, skipFreeForm: skipFreeForm) }
  }
  for type in assertable where seen.insert(type).inserted {
    distinct.append(type)
  }
  return distinct
}

/// Strips every trailing optional marker (`?`/`!`), including through surrounding parentheses such as
/// `(T!)` or `(T?)?`, so the assertion targets the core wrapped type and formats it for metatype
/// position (`any P` -> `(any P)`). `Optional<W>: AnyArgument` holds exactly when `W: AnyArgument`
/// (and `T!` is just `T?`), so each layer is conformance-equivalent to its wrapped type. Only sugar
/// markers are stripped, so `[Int?]` keeps its inner `?`; a longhand `Optional<W>` isn't peeled but is
/// still asserted whole, which remains correct.
private func unwrappedOptional(_ type: String) -> String {
  var current = TypeSyntax(stringLiteral: type)
  var peeled = false
  while true {
    let unparenthesized = withoutParentheses(current)
    if let optional = unparenthesized.as(OptionalTypeSyntax.self) {
      current = optional.wrappedType
      peeled = true
    } else if let implicitlyUnwrapped = unparenthesized.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
      current = implicitlyUnwrapped.wrappedType
      peeled = true
    } else {
      break
    }
  }
  let result = peeled ? current.trimmedDescription : type
  return expressionType(result)
}

/// The conformance assertion of one member: a local helper function named after the member, which takes
/// the metatype of each asserted type, and its call.
internal struct MemberConformanceAssertion {
  /// The helper's full name with its argument labels, such as `load(_:)`.
  let signature: String
  /// The helper's bare name without backticks, used to detect member/function shadowing.
  let bareHelperName: String
  /// The helper's spelled name (keeping backticks when needed).
  let helperName: String
  /// The asserted parameters in declaration order.
  let parameters: [AssertedType]
  /// The helper's declaration.
  let helper: String

  /// Renders the helper declaration, any local `typealias` needed to avoid shadowing by
  /// `shadowingNames`, and the call.
  func renderLines(
    shadowingNames: Set<String>,
    reservedNames: inout Set<String>,
    aliasCounter: inout Int
  ) -> [String] {
    var lines = [helper]
    var passed: [String] = []
    for parameter in parameters {
      let exprType: String
      if !typeIdentifierTokens(in: [parameter.type]).isDisjoint(with: shadowingNames) {
        while reservedNames.contains("_Type\(aliasCounter)") {
          aliasCounter += 1
        }
        let alias = "_Type\(aliasCounter)"
        aliasCounter += 1
        reservedNames.insert(alias)
        lines.append("typealias \(alias) = \(parameter.type)")
        exprType = alias
      } else {
        exprType = parameter.type
      }
      passed.append(
        parameter.label.map { "\(argumentLabel(for: $0)): \(exprType).self" } ?? "\(exprType).self"
      )
    }
    lines.append("\(helperName)(\(passed.joined(separator: ", ")))")
    return lines
  }
}

/// One assertion member covering the `@JS` members of an `@ExpoModule` or `@SharedObject` class, which
/// the class macro emits in place of the `@JS` peers: each member's helper and its call, in member order.
/// The helpers are local functions, so two helpers with the same name and labels (members that differ
/// only by argument types) sit in their own `do` block. Types referencing a member/helper name are bound
/// through a local `typealias` so they resolve in type position. Returns `nil` when no member has a
/// type to assert.
internal func classConformanceAssertions(
  _ assertions: [MemberConformanceAssertion],
  shadowingNames: Set<String> = []
) -> DeclSyntax? {
  guard !assertions.isEmpty else {
    return nil
  }
  let allShadowing = shadowingNames.union(assertions.map(\.bareHelperName))
  var reservedNames = allShadowing
  var signatureCounts: [String: Int] = [:]
  for assertion in assertions {
    signatureCounts[assertion.signature, default: 0] += 1
  }
  var aliasCounter = 0
  let lines = assertions.flatMap { assertion -> [String] in
    let rendered = assertion.renderLines(
      shadowingNames: allShadowing,
      reservedNames: &reservedNames,
      aliasCounter: &aliasCounter
    )
    guard signatureCounts[assertion.signature, default: 0] > 1 else {
      return rendered
    }
    return ["do {"] + rendered.map { "  \($0)" } + ["}"]
  }
  return """
    private func _assertTypesConformance() {
    \(raw: lines.joined(separator: "\n"))
    }
    """
}
