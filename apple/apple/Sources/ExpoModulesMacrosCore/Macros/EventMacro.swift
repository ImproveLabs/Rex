import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// Accessor macro applied to a function-typed `var` on a module or shared object, turning it into a
/// typed JavaScript event. A function-typed `var` can't be a stored property without an initializer,
/// so the macro expands it into a computed getter returning a closure that sends the event by name
/// through the event dispatcher of the module or the shared object:
///
///   @Event
///   var onProgress: (ProgressEvent) -> Void
///   // expands to:
///   var onProgress: (ProgressEvent) -> Void {
///     get {
///       return { [dispatcher = self._eventDispatcher] payload in dispatcher._dispatch("progress", payload) }
///     }
///   }
///
/// Core gives `BaseModule` and `SharedObject` the `_eventDispatcher`, so `@Event` works in their
/// subclasses. A class without it, such as an `@ExpoModule` class that doesn't inherit `Module`, fails
/// with "no member '_eventDispatcher'". The closure captures only the dispatcher, which doesn't keep
/// its emitter alive after core parts the emitter from its JavaScript object, so an author can store
/// the closure or hand it to a delegate without extending the emitter's lifetime. A call after that
/// is dropped: silently for a module, and with a warning that the JavaScript object is no longer
/// associated for a shared object. The closure has one strong reference as its context, so in an
/// optimized build creating it allocates nothing.
///
/// A no-payload event (`() -> Void`) dispatches through the dedicated `_dispatch(_:)` overload. The JS
/// event name defaults to the property name with the conventional `on` prefix stripped (see
/// `defaultEventName(for:)`); `@Event("customName")` overrides it verbatim.
///
/// The payload must be `JavaScriptEncodable`. A payload that can't conform, a tuple (see
/// `TupleConversion`) or a free-form type that holds `Any` (see `FreeFormConversion`), is passed with a
/// closure that encodes it, as `@JS` encodes such a value. A type that holds `Any` in another shape,
/// such as `[Int: Any]` or a tuple with a free-form element, is an error. The macro sees the type as
/// written, so a typealias of a free-form type is checked as `JavaScriptEncodable` and fails. The
/// dispatcher takes the payload as `sending`, so in the Swift 6 language mode a payload that isn't
/// `Sendable` needs `sending` in the function type: `(sending [String: Any]) -> Void`. The macro warns
/// about a free-form payload without it, which is never `Sendable`, with a Fix-It that adds it. The dispatcher encodes the
/// payload on the JS thread, so the compiler reports a payload whose conformance is isolated to the
/// main actor (for example, a hand-written conformance with `-default-isolation MainActor`) when the
/// getter isn't isolated to the main actor. The conformances that `@Record` and `@Union` add are
/// `nonisolated`.
///
/// The synthesized property is deliberately **not** isolated to `@JavaScriptActor`, unlike `@JS`
/// members: the dispatcher is non-isolated and schedules the dispatch onto the JS thread internally,
/// so the event is callable from any thread or isolation with no actor hop at the call site. It is
/// also self-contained: `@ExpoModule`/`@SharedObject` don't register `@Event` members anywhere. They
/// read the event names only to warn when two events share one (see `diagnoseEventNameCollisions`).
///
/// Two options change how the event is dispatched, and each one calls its own dispatcher method,
/// which is callable from any thread as well:
/// - `@Event(.inline)` calls `_dispatchInline`: on the JS thread the listeners run before the call
///   returns; on any other thread the event is scheduled, the same as `_dispatch`. It never blocks.
/// - `@Event(.blocking)` calls `_dispatchBlocking`: the listeners run before the call returns on any
///   thread, so a call from another thread blocks until the JS thread runs them.
///
/// As a **peer**, when the payload type needs a check, the macro emits a never-called conformance
/// assertion (see `TypeConformanceAssertion.swift`) checking that it is `JavaScriptEncodable`, so a
/// payload that can't be sent fails with a clear conformance error on the user's own declaration. An
/// event without a payload, or with a known-conforming primitive or a free-form payload, gets no peer.
public struct EventMacro: AccessorMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingAccessorsOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [AccessorDeclSyntax] {
    let event = try validatedEvent(of: node, on: declaration, in: context)
    if let warning = notSendingFreeFormPayloadWarning(for: event) {
      context.diagnose(warning)
    }
    // The closure's parameter and return types are inferred from the property's declared type
    // through the getter, so the body never has to spell the payload type. The dispatch option
    // picks the dispatcher method. A payload that can't conform to `JavaScriptEncodable` is passed
    // with a closure that encodes it into the slot.
    let method = event.dispatch.dispatchMethod
    let jsName = "\"\(event.jsName)\""
    let capture = "[dispatcher = self._eventDispatcher]"
    let closure: String
    if let encode = event.payloadType.flatMap(encoderClosure(forPayload:)) {
      closure = "{ \(capture) payload in dispatcher.\(method)(\(jsName), payload, encode: \(encode)) }"
    } else if event.hasPayload {
      closure = "{ \(capture) payload in dispatcher.\(method)(\(jsName), payload) }"
    } else {
      closure = "{ \(capture) in dispatcher.\(method)(\(jsName)) }"
    }
    return [
      """
      get {
        return \(raw: closure)
      }
      """
    ]
  }
}

/// The warning for a free-form payload that isn't `sending`. A type that holds `Any` isn't `Sendable`,
/// and the dispatcher takes the payload as `sending`, so in the Swift 6 language mode the closure
/// parameter can't be sent unless the function type marks it `sending`. The Fix-It adds `sending` when
/// the type has no other specifier, which `sending` might not combine with. The accessor expansion
/// reports it, so it's reported once.
private func notSendingFreeFormPayloadWarning(for event: EventMember) -> Diagnostic? {
  guard let parameterType = event.payloadParameterType, let payloadType = event.payloadType,
    !event.payloadSpecifiers.contains("sending"),
    freeFormConversion(of: TypeSyntax(stringLiteral: payloadType)) != nil
  else {
    return nil
  }
  let message = EventDiagnosticMessage(
    "@Event payload '\(payloadType)' isn't Sendable, so in the Swift 6 language mode the event can send it to JavaScript only as 'sending'. Write the type as 'sending \(payloadType)'",
    id: "event-free-form-not-sending",
    severity: .warning
  )
  guard event.payloadSpecifiers.isEmpty else {
    return Diagnostic(node: parameterType, message: message)
  }
  let sendingType = TypeSyntax(
    AttributedTypeSyntax(
      specifiers: [
        .simpleTypeSpecifier(SimpleTypeSpecifierSyntax(specifier: .keyword(.sending, trailingTrivia: .space)))
      ],
      baseType: parameterType.trimmed
    )
  )
  .with(\.leadingTrivia, parameterType.leadingTrivia)
  .with(\.trailingTrivia, parameterType.trailingTrivia)
  let fixIt = FixIt(
    message: EventFixItMessage("Add 'sending'", id: "event-add-sending"),
    changes: [.replace(oldNode: Syntax(parameterType), newNode: Syntax(sendingType))]
  )
  return Diagnostic(node: parameterType, message: message, fixIts: [fixIt])
}

/// The closure that encodes a payload of `type` into a slot, for a payload that can't conform to
/// `JavaScriptEncodable`: a tuple, through the tuple methods, or a free-form type that holds `Any`,
/// through the free-form methods. `nil` for any other type, which the dispatcher encodes itself.
private func encoderClosure(forPayload type: String) -> String? {
  if let tuple = tupleConversion(of: type) {
    return encoderClosure(encoding: tuple.encodeCall(of: "value", into: "slot"))
  }
  if let freeForm = freeFormConversion(of: TypeSyntax(stringLiteral: type)) {
    return "{ value, slot, runtime in slot.emplace(try \(freeForm.encodeExpression(of: "value"))) }"
  }
  return nil
}

extension EventMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    // Diagnostics are owned by the accessor expansion; an invalid declaration silently emits no
    // peer here so each error is reported once.
    guard let event = try? validatedEvent(of: node, on: declaration, in: context), let payloadType = event.payloadType
    else {
      return []
    }
    // One nested helper asserts that the payload type is `JavaScriptEncodable`, named after the
    // member so the member shows up in the diagnostic. A free-form payload is encoded by its closure,
    // and a known-conforming primitive needs no assertion. A payload that holds a tuple is encoded
    // element by element (see `TupleConversion`), so the types in it are asserted in its place.
    // `_dispatchInline` and `_dispatchBlocking` also take a payload that isn't `Copyable`, so with
    // those options, and for the element types of a tuple, the assertion allows one. The scheduled
    // `_dispatch(_:_:)` takes only a `Copyable` payload.
    let name = event.swiftName
    let tupleElementTypes = tupleConversion(of: payloadType)?.conformingTypes
    let payloads: [String]
    if let tupleElementTypes {
      payloads = distinctAssertableTypes(tupleElementTypes, constraint: javaScriptEncodableProtocolName)
    } else if freeFormConversion(of: TypeSyntax(stringLiteral: payloadType)) != nil {
      payloads = []
    } else {
      payloads = assertableBoundaryType(payloadType, constraint: javaScriptEncodableProtocolName).map { [$0] } ?? []
    }
    guard !payloads.isEmpty else {
      return []
    }
    let allowsNonCopyable = tupleElementTypes != nil || event.dispatch != .scheduled
    let constraint =
      allowsNonCopyable ? "\(javaScriptEncodableProtocolName) & ~Copyable" : javaScriptEncodableProtocolName
    let parameters = payloads.map { _ in opaqueMetatypeParameter(constraint: constraint) }
    let helper = "func \(name)(\(parameters.joined(separator: ", "))) {}"
    let call = "\(name)(\(payloads.map { "\($0).self" }.joined(separator: ", ")))"
    let peerName = derivedIdentifier(from: name, prefix: "_assertTypesConformance_")
    return [
      """
      private func \(raw: peerName)() {
      \(raw: helper)
      \(raw: call)
      }
      """
    ]
  }
}

/// What the expansions need to know about a validated `@Event` declaration: the property name, the
/// JS event name (after an `@Event("…")` override), and the payload type when the function type
/// takes one.
private struct EventMember {
  let swiftName: String
  let jsName: String
  /// The payload type as written, without its specifiers, or `nil` for a no-payload `() -> Void` event.
  let payloadType: String?
  /// The payload parameter's type in the declaration, with its specifiers.
  let payloadParameterType: TypeSyntax?
  /// The specifiers written before the payload type, such as `sending`.
  let payloadSpecifiers: [String]
  /// How the event is dispatched, from the `.inline` or `.blocking` option.
  let dispatch: EventDispatch

  var hasPayload: Bool {
    return payloadType != nil
  }
}

/// Validates the declaration `@Event` is attached to and reads the event out of it. The checks
/// mirror what the expansion relies on: a single-binding instance `var` (the macro synthesizes a
/// computed getter, so `let`, accessors, and initializers are all incompatible) whose type is a
/// function type returning `Void` with at most one payload parameter, which holds no closure.
private func validatedEvent(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) throws -> EventMember {
  if let classDecl = context.lexicalContext.first?.as(ClassDeclSyntax.self),
    inheritsFromViewState(classDecl) || classDecl.attributes.firstAttribute(named: "ViewState") != nil
  {
    throw DiagnosticsError(diagnostics: [
      Diagnostic(
        node: node,
        message: EventDiagnosticMessage(
          "@Event can't be used in a 'ViewState' subclass: declare view events as function-typed properties on the @ViewProps struct instead",
          id: "event-in-view-state"
        )
      )
    ])
  }
  guard let varDecl = declaration.as(VariableDeclSyntax.self) else {
    throw MacroExpansionErrorMessage("@Event can only be applied to a property")
  }
  if let jsAttribute = varDecl.attributes.firstAttribute(named: "JS") {
    throw jsAttributeDiagnostic(for: jsAttribute)
  }
  // The compiler also rejects accessor macros on a `let`, but with a generic message; this one says
  // what to do instead and carries the fix-it doing it. The synthesized property is getter-only, so
  // switching to `var` loses nothing.
  if varDecl.bindingSpecifier.tokenKind == .keyword(.let) {
    throw letBindingDiagnostic(for: varDecl)
  }
  if let typeLevelModifier = varDecl.modifiers.first(where: isTypeLevelModifier) {
    throw typeLevelModifierDiagnostic(for: typeLevelModifier)
  }
  guard varDecl.bindings.count == 1, let binding = varDecl.bindings.first,
    let identifier = binding.pattern.as(IdentifierPatternSyntax.self)
  else {
    throw MacroExpansionErrorMessage(
      "@Event must be applied to a single named property. Declare each event separately"
    )
  }
  if let initializer = binding.initializer {
    throw initialValueDiagnostic(for: initializer, in: binding, of: varDecl)
  }
  if binding.accessorBlock != nil {
    throw MacroExpansionErrorMessage(
      "@Event property cannot declare its own accessors: the macro synthesizes the getter"
    )
  }
  guard let functionType = underlyingFunctionType(of: binding.typeAnnotation?.type) else {
    throw MacroExpansionErrorMessage(
      "@Event property must declare a function type, such as '(Payload) -> Void' or '() -> Void'"
    )
  }
  if let asyncSpecifier = functionType.effectSpecifiers?.asyncSpecifier {
    throw DiagnosticsError(diagnostics: [
      Diagnostic(
        node: asyncSpecifier,
        message: EventDiagnosticMessage(
          "@Event function type can't be 'async': an event dispatches synchronously to JavaScript",
          id: "event-async-closure"
        )
      )
    ])
  }
  guard isVoidReturn(functionType.returnClause.type) else {
    throw returnTypeDiagnostic(for: functionType.returnClause.type)
  }
  guard functionType.parameters.count <= 1 else {
    throw MacroExpansionErrorMessage(
      "@Event function type takes at most one payload parameter. Combine multiple values into a single record"
    )
  }
  let payloadType: String?
  var payloadParameterType: TypeSyntax? = nil
  var payloadSpecifiers: [String] = []
  if let parameter = functionType.parameters.first {
    if parameter.ellipsis != nil {
      throw DiagnosticsError(diagnostics: [
        Diagnostic(
          node: parameter,
          message: EventDiagnosticMessage(
            "@Event payload can't be variadic. Pass an array instead",
            id: "event-variadic-payload"
          )
        )
      ])
    }
    let specified = SpecifiedType(parameter.type)
    if let unsupported = specified.unsupportedSpecifier {
      throw DiagnosticsError(diagnostics: [
        Diagnostic(
          node: parameter.type,
          message: EventDiagnosticMessage(
            "@Event payload can't be '\(unsupported)': the payload is encoded and sent to JavaScript, which can't write it back or share its isolation",
            id: "event-payload-specifier"
          )
        )
      ])
    }
    // The payload is encoded to JavaScript, and a native closure can't be encoded.
    if let payloadClosure = firstFunctionType(in: specified.type) {
      throw DiagnosticsError(diagnostics: [
        Diagnostic(
          node: payloadClosure,
          message: EventDiagnosticMessage(
            "@Event payload can't hold a closure: the payload is encoded to JavaScript, and a native closure can't be encoded",
            id: "event-closure-payload"
          )
        )
      ])
    }
    // A type that holds `Any` converts only in the shapes of the free-form methods, as for `@JS`.
    if isUnconvertibleFreeFormType(specified.type) {
      throw DiagnosticsError(diagnostics: [
        Diagnostic(
          node: parameter.type,
          message: EventDiagnosticMessage(
            "@Event payload can't be '\(specified.type.trimmedDescription)': a type holding 'Any' converts to JavaScript only when it's built from 'Any', arrays, String-keyed dictionaries and optionals. Use one of those shapes, such as '[String: Any]', or a @Record",
            id: "event-free-form-unsupported"
          )
        )
      ])
    }
    payloadType = specified.type.trimmedDescription
    payloadParameterType = parameter.type
    payloadSpecifiers = specified.specifiers
  } else {
    payloadType = nil
  }

  try validateEventNameArgument(of: node)
  let swiftName = identifier.identifier.text
  let dispatch = try eventDispatch(of: node)
  return EventMember(
    swiftName: swiftName,
    jsName: jsNameArgument(of: node) ?? swiftStringLiteralContent(defaultEventName(for: withoutBackticks(swiftName))),
    payloadType: payloadType,
    payloadParameterType: payloadParameterType,
    payloadSpecifiers: payloadSpecifiers,
    dispatch: dispatch
  )
}

/// Member names accepted as an implicit-base member expression in `@Event`'s first argument position
/// (known `EventOptions` cases plus `Optional.none`, which behaves like `nil`).
private let knownEventOptionMembers: Set<String> = ["inline", "blocking", "none"]

/// Throws if the first unlabeled argument of `@Event(...)` is a non-literal event name (such as a
/// variable, constant, or interpolated string) rather than a plain string literal, `nil`, or an
/// `EventOptions` value.
private func validateEventNameArgument(of node: AttributeSyntax) throws {
  guard let arguments = node.arguments?.as(LabeledExprListSyntax.self),
    let first = arguments.first,
    first.label == nil
  else {
    return
  }
  let expression = first.expression
  if let literal = expression.as(StringLiteralExprSyntax.self) {
    if literalContent(of: literal) == nil {
      throw nonLiteralEventNameDiagnostic(for: expression)
    }
    return
  }
  if expression.is(NilLiteralExprSyntax.self) || expression.is(ArrayExprSyntax.self) {
    return
  }
  if let member = expression.as(MemberAccessExprSyntax.self),
    isOptionBase(member.base, optionType: "EventOptions"),
    member.base != nil || knownEventOptionMembers.contains(member.declName.baseName.text)
  {
    return
  }
  throw nonLiteralEventNameDiagnostic(for: expression)
}

private func nonLiteralEventNameDiagnostic(for expression: ExprSyntax) -> DiagnosticsError {
  return DiagnosticsError(diagnostics: [
    Diagnostic(
      node: expression,
      message: EventDiagnosticMessage(
        "@Event name must be a string literal without interpolation: the macro reads the event name from the source, so it can't be a variable, a constant or an interpolated string",
        id: "event-name-literal"
      )
    )
  ])
}

/// How an `@Event` is dispatched to JavaScript, picked by its option.
private enum EventDispatch {
  case scheduled
  case inline
  case blocking

  /// The method of the event dispatcher that sends the event.
  var dispatchMethod: String {
    switch self {
    case .scheduled:
      return "_dispatch"
    case .inline:
      return "_dispatchInline"
    case .blocking:
      return "_dispatchBlocking"
    }
  }
}

/// Reads the dispatch option of an `@Event` attribute. `.inline` and `.blocking` exclude each other.
private func eventDispatch(of node: AttributeSyntax) throws -> EventDispatch {
  let isInline = hasOption(node, named: "inline", optionType: "EventOptions")
  let isBlocking = hasOption(node, named: "blocking", optionType: "EventOptions")
  if isInline && isBlocking {
    throw conflictingOptionsDiagnostic(in: node)
  }
  if isInline {
    return .inline
  }
  if isBlocking {
    return .blocking
  }
  return .scheduled
}

/// The error for `@Event(.inline, .blocking)`, with a single Fix-It that removes every occurrence of
/// the conflicting option written last. One Fix-It (rather than one for each option) lets the `fix`
/// command apply it, since it skips a diagnostic with alternatives.
private func conflictingOptionsDiagnostic(in node: AttributeSyntax) -> DiagnosticsError {
  let message = EventDiagnosticMessage(
    "@Event can't be both '.inline' and '.blocking': '.blocking' also runs the listeners inline on the JS thread. Remove one of the options",
    id: "event-conflicting-options"
  )
  guard let arguments = node.arguments?.as(LabeledExprListSyntax.self),
    let index = arguments.lastIndex(where: { $0.label == nil && isDispatchOption($0.expression) }),
    let optionName = arguments[index].expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
  else {
    return DiagnosticsError(diagnostics: [Diagnostic(node: node, message: message)])
  }
  let fixedNode = removingArguments(
    where: { $0.label == nil && namesOption($0.expression, optionName, optionType: "EventOptions") },
    from: node
  )
  guard !hasOption(fixedNode, named: optionName, optionType: "EventOptions") else {
    return DiagnosticsError(diagnostics: [Diagnostic(node: node, message: message)])
  }
  let fixIt = FixIt(
    message: EventFixItMessage("Remove '.\(optionName)'", id: "event-remove-option"),
    changes: [
      .replace(oldNode: Syntax(node), newNode: Syntax(fixedNode))
    ]
  )
  return DiagnosticsError(diagnostics: [Diagnostic(node: node, message: message, fixIts: [fixIt])])
}

/// True when the expression is the `.inline` or `.blocking` option (or `EventOptions.<option>`).
private func isDispatchOption(_ expression: ExprSyntax) -> Bool {
  return namesOption(expression, "inline", optionType: "EventOptions")
    || namesOption(expression, "blocking", optionType: "EventOptions")
}

/// The JS name of an `@Event` property: the `@Event("…")` override, or the default name derived from
/// the property name. `nil` when the declaration isn't a single named property, which the macro reports.
internal func eventJSName(of varDecl: VariableDeclSyntax, attribute: AttributeSyntax) -> String? {
  guard varDecl.bindings.count == 1, let identifier = varDecl.bindings.first?.pattern.as(IdentifierPatternSyntax.self)
  else {
    return nil
  }
  return jsNameArgument(of: attribute)
    ?? swiftStringLiteralContent(defaultEventName(for: withoutBackticks(identifier.identifier.text)))
}

// MARK: - Default event name

/// The default JS event name for a property: the Swift name with the conventional `on` prefix
/// stripped and the remainder decapitalized (`onStatusChange` → `statusChange`). The two sides
/// idiomatically want different names: the Swift property reads as invoking a handler
/// (`self.onStatusChange(…)`) and the prefix keeps it from colliding with a state property
/// (`status`), while JS listens by bare name (`addListener("statusChange")`, the Node/DOM idiom
/// that module and shared-object events follow). Names without the prefix (`statusChange`,
/// `online`) pass through verbatim, and an explicit `@Event("name")` override is never
/// transformed — that's also the escape hatch for legacy `onX` wire names.
private func defaultEventName(for swiftName: String) -> String {
  guard swiftName.hasPrefix("on") else {
    return swiftName
  }
  let rest = swiftName.dropFirst(2)
  guard let first = rest.first, first.isUppercase else {
    return swiftName
  }
  return decapitalized(String(rest))
}

/// Lowercases the leading uppercase run the way Swift's API importer does: a single leading
/// capital is lowercased (`StatusChange` → `statusChange`); a longer acronym run keeps its last
/// capital when a lowercase letter follows it, since that capital starts the next word
/// (`URLChange` → `urlChange`, `URL` → `url`).
private func decapitalized(_ name: String) -> String {
  let runEnd = name.firstIndex { !$0.isUppercase } ?? name.endIndex
  if name[..<runEnd].count > 1 && runEnd != name.endIndex {
    let lastCapital = name.index(before: runEnd)
    return name[..<lastCapital].lowercased() + name[lastCapital...]
  }
  return name[..<runEnd].lowercased() + name[runEnd...]
}

// MARK: - The `let` diagnostic

/// The error for `@Event let`, attached to the `let` keyword itself and carrying a fix-it that
/// replaces it with `var`. Unlike the other checks (plain thrown messages located at the attribute),
/// this one is a structured `Diagnostic` so Xcode can offer the one-click fix.
private func letBindingDiagnostic(for varDecl: VariableDeclSyntax) -> DiagnosticsError {
  let specifier = varDecl.bindingSpecifier
  let fixIt = FixIt(
    message: EventFixItMessage("Replace 'let' with 'var'", id: "event-let-to-var"),
    changes: [
      // Rewriting just the token's kind keeps its surrounding trivia (indentation, the space
      // before the property name) intact.
      .replace(
        oldNode: Syntax(specifier),
        newNode: Syntax(specifier.with(\.tokenKind, .keyword(.var)))
      )
    ]
  )
  let message = EventDiagnosticMessage(
    "@Event must be applied to a 'var': it expands into a computed property, which a 'let' cannot be. The synthesized property is read-only anyway",
    id: "event-on-let"
  )
  return DiagnosticsError(diagnostics: [
    Diagnostic(node: specifier, message: message, fixIts: [fixIt])
  ])
}

// MARK: - Declaration shape diagnostics

/// The error for `@Event @JS var`, attached to `@JS` and carrying a fix-it that removes it. An event
/// is exposed to JavaScript through `addListener`, so `@JS` has nothing to add. Removing it also
/// removes the error `@JS` reports for a property with a closure type.
private func jsAttributeDiagnostic(for attribute: AttributeSyntax) -> DiagnosticsError {
  let fixIt = FixIt(
    message: EventFixItMessage("Remove '@JS'", id: "event-remove-js"),
    changes: removalChanges(of: attribute)
  )
  let message = EventDiagnosticMessage(
    "@Event and @JS can't be combined on the same property: an event is exposed to JavaScript on its own. Remove @JS",
    id: "event-with-js"
  )
  return DiagnosticsError(diagnostics: [Diagnostic(node: attribute, message: message, fixIts: [fixIt])])
}

/// The error for `@Event static var` or `@Event class var`, attached to the modifier and carrying a
/// fix-it that removes it.
private func typeLevelModifierDiagnostic(for modifier: DeclModifierSyntax) -> DiagnosticsError {
  let keyword = modifier.name.text
  let fixIt = FixIt(
    message: EventFixItMessage("Remove '\(keyword)'", id: "event-remove-type-level-modifier"),
    changes: removalChanges(of: modifier)
  )
  let message = EventDiagnosticMessage(
    "@Event must be an instance property: events are emitted from a module or shared object instance. Remove '\(keyword)'",
    id: "event-type-level"
  )
  return DiagnosticsError(diagnostics: [Diagnostic(node: modifier, message: message, fixIts: [fixIt])])
}

/// The error for an `@Event` property with an initial value, attached to the initializer. When the
/// property declares its type, a fix-it removes the initial value; without the type, the property
/// would be left with no type at all.
private func initialValueDiagnostic(
  for initializer: InitializerClauseSyntax,
  in binding: PatternBindingSyntax,
  of varDecl: VariableDeclSyntax
) -> DiagnosticsError {
  let message = EventDiagnosticMessage(
    "@Event property can't have an initial value: the macro synthesizes the closure. Remove the initial value",
    id: "event-initial-value"
  )
  guard binding.typeAnnotation != nil else {
    return DiagnosticsError(diagnostics: [Diagnostic(node: initializer, message: message)])
  }
  // The type before the initializer takes over the trailing trivia of the initializer, so the space
  // before `=` doesn't stay behind.
  var newBinding = binding.with(\.initializer, nil)
  newBinding.typeAnnotation?.trailingTrivia = initializer.trailingTrivia
  let fixIt = FixIt(
    message: EventFixItMessage("Remove the initial value", id: "event-remove-initial-value"),
    changes: [
      .replace(
        oldNode: Syntax(varDecl),
        newNode: Syntax(varDecl.with(\.bindings, PatternBindingListSyntax([newBinding])))
      )
    ]
  )
  return DiagnosticsError(diagnostics: [Diagnostic(node: initializer, message: message, fixIts: [fixIt])])
}

/// The error for an `@Event` function type that doesn't return `Void`, attached to the return type
/// and carrying a fix-it that replaces it with `Void`.
private func returnTypeDiagnostic(for returnType: TypeSyntax) -> DiagnosticsError {
  let voidType = TypeSyntax(IdentifierTypeSyntax(name: .identifier("Void")))
    .with(\.leadingTrivia, returnType.leadingTrivia)
    .with(\.trailingTrivia, returnType.trailingTrivia)
  let fixIt = FixIt(
    message: EventFixItMessage("Replace '\(returnType.trimmedDescription)' with 'Void'", id: "event-return-void"),
    changes: [.replace(oldNode: Syntax(returnType), newNode: Syntax(voidType))]
  )
  let message = EventDiagnosticMessage(
    "@Event function type must return 'Void': an event dispatches to JavaScript and has no return value",
    id: "event-non-void-return"
  )
  return DiagnosticsError(diagnostics: [Diagnostic(node: returnType, message: message, fixIts: [fixIt])])
}

private struct EventDiagnosticMessage: ExpoDiagnosticMessage {
  let message: String
  let id: String
  let severity: DiagnosticSeverity

  init(_ message: String, id: String, severity: DiagnosticSeverity = .error) {
    self.message = message
    self.id = id
    self.severity = severity
  }
}

private struct EventFixItMessage: FixItMessage {
  let message: String
  let fixItID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.fixItID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}

// MARK: - Declaration shape helpers

private func isTypeLevelModifier(_ modifier: DeclModifierSyntax) -> Bool {
  return modifier.name.tokenKind == .keyword(.static) || modifier.name.tokenKind == .keyword(.class)
}

/// The function type underlying a property's type annotation, unwrapping attributes
/// (`@Sendable (P) -> Void`) and single-element parentheses (`((P) -> Void)`). Returns `nil` when
/// the annotation is missing or isn't a function type, including an optional function type:
/// an event is always present, never `nil`.
private func underlyingFunctionType(of type: TypeSyntax?) -> FunctionTypeSyntax? {
  guard let type else {
    return nil
  }
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return underlyingFunctionType(of: attributed.baseType)
  }
  if let tuple = type.as(TupleTypeSyntax.self),
    tuple.elements.count == 1, let element = tuple.elements.first,
    element.firstName == nil || element.firstName?.tokenKind == .wildcard
  {
    return underlyingFunctionType(of: element.type)
  }
  return type.as(FunctionTypeSyntax.self)
}

/// True when the function type's return is written as `Void` / `()`. Function types always carry an
/// explicit return clause, so unlike a function declaration there's no "absent" case. A module-qualified
/// `Swift.Void` and redundant parentheses (`(Void)`, `(())`) are accepted too, so a valid void return
/// written one of those ways isn't rejected with a misleading "must return 'Void'" diagnostic.
private func isVoidReturn(_ type: TypeSyntax) -> Bool {
  // Peel single-element, unlabeled parentheses: `(Void)` and `(())` are the same type as their content.
  if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1,
    let element = tuple.elements.first,
    element.firstName == nil || element.firstName?.tokenKind == .wildcard
  {
    return isVoidReturn(element.type)
  }
  let text = type.trimmedDescription
  return text == "Void" || text == "()" || text == "Swift.Void"
}
