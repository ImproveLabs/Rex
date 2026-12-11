import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// The members that `@ExpoView` adds to a UIKit view for its `@JS` functions and synchronous properties, or none
/// when the view has no `@JS` member that can be bound:
///
///   public nonisolated static var _hasJSMembers: Bool { true }
///
///   @JavaScriptActor
///   public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
///     prototype.setProperty("play") { … }
///   }
///
/// Core calls `_decorateView(prototype:in:)` once per runtime, when JavaScript first reads the view from
/// its module, and the React component of the view adds the object to the prototype chain of each host
/// instance. So `ref.current.play()` calls the function on the view of that instance.
///
/// A function runs on the main actor, where the view is, and binds as an async function, which returns a promise: the
/// arguments decode on the JavaScript thread, the function runs on the main actor, and the result encodes on the
/// JavaScript thread (see `Receiver.view`). So the arguments and the result must be `Sendable`, which
/// `_assertTypesConformance()` asserts next to the conversions, to report a type on the view. The binding calls a
/// `nonisolated` or `@JavaScriptActor` function from the JavaScript thread instead (see `runsOnJavaScriptThread(_:)`),
/// as for a function of a module: as a synchronous function, or as an async function when it's `async`. Its binding
/// finds the view with `withMountedView(_:)` before the call, and keeps it until the call returns.
///
/// A property binds as an accessor that JavaScript reads and writes synchronously, on the JavaScript thread (see
/// `JSProperty.viewDecorateStatements(object:typeName:)`). The member attribute role of `@ExpoView` isolates a
/// computed property or a `let` to `@JavaScriptActor`, unless it's `nonisolated`, and keeps the value of a
/// `nonisolated` stored `var` in a mutex (see `viewMemberAttribute(for:in:viewAttribute:)`). Either way, the compiler doesn't let the
/// property use the state of the view on the main actor, only state that is safe there, such as a mutex that the view
/// updates on the main thread, or a stored property isolated to `@JavaScriptActor`.
///
/// Only instance functions and instance properties bind. `@JS` reports the other members that it can't bind on a
/// view (a property isolated to another global actor than `@JavaScriptActor`, a stored `var` that is neither
/// `nonisolated` nor `@JavaScriptActor` or that the mutex can't keep, a `lazy` or `.cached` property, an initializer,
/// a static member, `.concurrent`, `.withAsync`, a function isolated to another global actor than `@MainActor` and
/// `@JavaScriptActor`, the runtime parameter, a closure that isn't `@Sendable` and JavaScript values in a function on
/// the main actor, and the runtime parameter and a returned JavaScript value in an `async` function on the JavaScript
/// thread), and they're left out here, so the build reports only those errors. A property whose mutex would take the
/// name of another member is reported here, and left out too (see `mutexStorageNameCollision(of:in:viewAttribute:)`).
/// A view binds no member written in JavaScript: this reports each use of `#script` (see
/// `diagnoseScriptCallsInView`) and leaves out its member.
internal func viewMembers(
  of classDecl: ClassDeclSyntax,
  macroName: String = "@ExpoView",
  viewAttribute: AttributeSyntax,
  overridesBase: Bool = false,
  in context: some MacroExpansionContext
) -> [DeclSyntax] {
  let typeName = classDecl.name.text
  let aliases = TupleTypeAliases(in: classDecl.memberBlock)
  var functions: [(function: JSFunction, receiver: Receiver)] = []
  var properties: [JSProperty] = []
  var assertions: [MemberConformanceAssertion] = []

  for member in classDecl.memberBlock.members {
    let originalDecl = member.decl
    if let originalVarDecl = originalDecl.as(VariableDeclSyntax.self),
      let originalAttribute = originalVarDecl.attributes.firstAttribute(named: "JS"),
      let varDecl = aliases.resolving(originalDecl).as(VariableDeclSyntax.self),
      let attribute = varDecl.attributes.firstAttribute(named: "JS"),
      isBindableViewProperty(varDecl, attribute: originalAttribute),
      !containsScriptCall(originalVarDecl)
    {
      if let collision = mutexStorageNameCollision(of: originalVarDecl, in: classDecl, viewAttribute: viewAttribute) {
        context.diagnose(mutexStorageNameCollisionDiagnostic(collision, of: originalVarDecl, macroName: macroName))
        continue
      }
      properties.append(
        contentsOf: collectProperties(varDecl: varDecl, attribute: attribute, originalVarDecl: originalVarDecl)
      )
      assertions.append(contentsOf: jsConformanceAssertionBodies(for: varDecl))
      continue
    }
    guard let originalFuncDecl = originalDecl.as(FunctionDeclSyntax.self),
      let originalAttribute = originalFuncDecl.attributes.firstAttribute(named: "JS"),
      let funcDecl = aliases.resolving(originalDecl).as(FunctionDeclSyntax.self),
      let attribute = funcDecl.attributes.firstAttribute(named: "JS"),
      isBindableViewFunction(funcDecl, attribute: originalAttribute),
      !containsScriptCall(originalFuncDecl)
    else {
      continue
    }
    let function = JSFunction(
      funcDecl: funcDecl,
      attribute: attribute,
      originalFuncDecl: originalFuncDecl,
      originalAttribute: originalAttribute
    )
    if runsOnJavaScriptThread(funcDecl) {
      functions.append((function, .instance(unwrapStatement: mountedViewStatement(typeName: typeName))))
      assertions.append(contentsOf: jsConformanceAssertionBodies(for: funcDecl))
    } else {
      functions.append((function.viewFunction, .view(typeName: typeName)))
      assertions.append(contentsOf: viewFunctionConformanceAssertionBodies(for: funcDecl))
    }
  }

  diagnoseJSInIfConfig(in: classDecl.memberBlock, in: context)
  diagnoseScriptCallsInView(in: classDecl.memberBlock, macroName: macroName, in: context)
  diagnoseJSNameCollisions(functions: functions.map(\.function), properties: properties, in: context)
  diagnoseReservedJSNames(functions: functions.map(\.function), properties: properties, on: .view, in: context)

  guard !functions.isEmpty || !properties.isEmpty else {
    return []
  }
  let object = Phase.prototype.rawValue
  let bindings =
    functions.map {
      $0.function.decorateStatements(object: object, receiver: $0.receiver, owner: "\(typeName).prototype")
    }
    + properties.map { $0.viewDecorateStatements(object: object, typeName: typeName) }
  let access =
    overridesBase && classDecl.modifiers.contains { $0.name.tokenKind == .keyword(.open) } ? "open" : "public"
  let hasJSMembersModifiers = overridesBase ? "\(access) nonisolated override class" : "public nonisolated static"
  let decorateModifiers = overridesBase ? "\(access) override class" : "public static"
  var members: [DeclSyntax] = [
    "\(raw: hasJSMembersModifiers) var _hasJSMembers: Bool { true }",
    """
    @JavaScriptActor
    \(raw: decorateModifiers) func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
    \(raw: bindings.joined(separator: "\n"))
    }
    """,
  ]
  if let assertion = classConformanceAssertions(
    assertions,
    shadowingNames: declaredValueAndFunctionMemberNames(in: classDecl)
  ) {
    members.append(assertion)
  }
  return members
}

/// The statement that finds the view of a function on the JavaScript thread and binds it to `_self`: it decodes the
/// JavaScript `this` as a `NativeViewReference` and gets the mounted view from its `withMountedView(_:)`, which
/// throws when the view isn't mounted. The view stays alive while `_self` holds it, also when the main thread unmounts
/// it meanwhile, since `ExpoNativeView` deinitializes on the main thread. An async binding runs the statement in its
/// synchronous phase, so the async body starts with the view.
private func mountedViewStatement(typeName: String) -> String {
  return "let _self = try NativeViewReference<\(typeName)>.decode(this, in: runtime).withMountedView { $0 }"
}

/// Whether `@ExpoView` binds the `@JS` function to JavaScript: an instance function with a signature that `@JS`
/// accepts, without `.concurrent` or `.withAsync`, and not isolated to another global actor than `@MainActor` and
/// `@JavaScriptActor`. A function on the main actor can't take the runtime parameter, a JavaScript value or a closure
/// that isn't `@Sendable`, and an `async` function on the JavaScript thread can't take the runtime parameter or
/// return a JavaScript value. `@JS` reports each of the others.
private func isBindableViewFunction(_ funcDecl: FunctionDeclSyntax, attribute: AttributeSyntax) -> Bool {
  guard !hasUnsupportedJSSignature(funcDecl),
    !isTypeLevel(funcDecl.modifiers),
    !hasOption(attribute, named: "concurrent", optionType: "JSOptions"),
    asyncVariantOption(of: attribute) == nil,
    viewFunctionGlobalActorAttribute(of: funcDecl) == nil
  else {
    return false
  }
  guard runsOnJavaScriptThread(funcDecl) else {
    return isBindableMainActorFunction(funcDecl)
  }
  let parameters = funcDecl.signature.parameterClause.parameters
  guard funcDecl.signature.effectSpecifiers?.asyncSpecifier != nil else {
    return true
  }
  return !parameters.contains(where: isRuntimeParameter) && !returnsJavaScriptThreadBoundType(funcDecl)
}

/// Whether `@ExpoView` binds the `@JS` property to JavaScript: an instance property that isn't isolated to another
/// global actor than `@JavaScriptActor`, isn't `lazy` or `.cached`, has no `async` getter, and isn't a stored `var`
/// that `storedViewPropertyProblem(of:)` reports. `@JS` reports each of the others.
private func isBindableViewProperty(_ varDecl: VariableDeclSyntax, attribute: AttributeSyntax) -> Bool {
  return nonJavaScriptActorGlobalActorAttribute(of: varDecl) == nil
    && !isTypeLevel(varDecl.modifiers)
    && !isLazy(varDecl.modifiers)
    && !hasCachedOption(attribute)
    && !hasUnsupportedJSSignature(varDecl)
    && !varDecl.bindings.contains { asyncGetterSpecifier($0) != nil }
    && storedViewPropertyProblem(of: varDecl) == nil
}

/// Whether the modifiers make the member `nonisolated`, also as `nonisolated(unsafe)`.
private func isNonisolated(_ modifiers: DeclModifierListSyntax) -> Bool {
  return modifiers.contains { $0.name.tokenKind == .keyword(.nonisolated) }
}

/// Whether the modifiers make the member `nonisolated` without `(unsafe)`, so that the compiler checks the state that
/// it uses.
private func isCheckedNonisolated(_ modifiers: DeclModifierListSyntax) -> Bool {
  return modifiers.contains { $0.name.tokenKind == .keyword(.nonisolated) && $0.detail == nil }
}

/// Whether the property is a stored `var`, also a `lazy` one or one with `willSet` or `didSet`.
private func isStoredVariable(_ varDecl: VariableDeclSyntax) -> Bool {
  return varDecl.bindingSpecifier.tokenKind == .keyword(.var) && varDecl.bindings.allSatisfy(isStoredBinding)
}

/// The attribute that `@ExpoView` adds to a member of a UIKit view, or `nil` when it adds none. JavaScript reads and
/// writes a `@JS` instance property of a view synchronously on the JavaScript thread, so the binding uses it there,
/// while the view is isolated to the main actor:
///
/// - A `nonisolated` stored `var` gets `@_MutexStored`, which keeps its value in a mutex, so that the view
///   and JavaScript share it (see `MutexStoredMacro`). It gets nothing when the name of the mutex is taken (see
///   `mutexStorageNameCollision(of:in:viewAttribute:)`).
/// - A computed property or a `let` that doesn't choose its isolation, with `nonisolated` or a global actor, gets
///   `@JavaScriptActor`.
///
/// A stored `var` that doesn't choose its isolation gets nothing, and `@JS` reports it with a Fix-It for each choice:
/// `@JS` gets the declaration with the attributes that this role adds, so it couldn't tell an added `@JavaScriptActor`
/// from a written one. A function keeps its isolation: the main actor of the view, where it returns a promise, or
/// `nonisolated` or `@JavaScriptActor` when it's written.
internal func viewMemberAttribute(
  for member: some DeclSyntaxProtocol,
  in classDecl: ClassDeclSyntax,
  viewAttribute: AttributeSyntax
) -> AttributeSyntax? {
  guard let varDecl = member.as(VariableDeclSyntax.self),
    varDecl.attributes.firstAttribute(named: "JS") != nil,
    !isTypeLevel(varDecl.modifiers),
    !varDecl.attributes.contains(where: hasGlobalActorShape)
  else {
    return nil
  }
  guard isStoredVariable(varDecl) else {
    return isNonisolated(varDecl.modifiers) ? nil : "@JavaScriptActor"
  }
  guard needsMutexStorage(varDecl),
    varDecl.attributes.firstAttribute(named: "_MutexStored") == nil,
    mutexStorageNameCollision(of: varDecl, in: classDecl, viewAttribute: viewAttribute) == nil
  else {
    return nil
  }
  return "@_MutexStored"
}

/// Whether `@ExpoView` keeps the value of the `@JS` property of a view in a mutex: a `nonisolated` stored `var`,
/// without `(unsafe)`, `lazy` or a global actor, that `@_MutexStored` can keep.
private func needsMutexStorage(_ varDecl: VariableDeclSyntax) -> Bool {
  return isStoredVariable(varDecl)
    && !isLazy(varDecl.modifiers)
    && !varDecl.attributes.contains(where: hasGlobalActorShape)
    && isCheckedNonisolated(varDecl.modifiers)
    && mutexStorageProblem(of: varDecl) == nil
}

/// The name of the mutex that `@_MutexStored` adds for a property: the name of the property with a `_` prefix.
internal func mutexStorageName(of binding: PatternBindingSyntax) -> String? {
  guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else {
    return nil
  }
  return "_\(withoutBackticks(identifier.text))"
}

/// A name that the mutex of a property would take, which another member of the view already has.
internal enum MutexStorageNameCollision {
  /// The view declares a member with the name.
  case declared(String)
  /// `@ExpoView` generates a member with the name.
  case generated(String)
}

/// The collision of the name of the mutex of a `@JS` property of a view with another member, or `nil` when the name
/// is free or the property gets no mutex. The compiler reports several errors in the generated code for such a
/// collision, so `@ExpoView` doesn't add `@_MutexStored`, reports the property, and leaves it out. It generates
/// `_hasJSMembers` and `_decorateView` in a view with `@JS` members, and `_jsName` when the view has a name argument.
internal func mutexStorageNameCollision(
  of varDecl: VariableDeclSyntax,
  in classDecl: ClassDeclSyntax,
  viewAttribute: AttributeSyntax
) -> MutexStorageNameCollision? {
  guard needsMutexStorage(varDecl),
    let binding = varDecl.bindings.first,
    let name = mutexStorageName(of: binding)
  else {
    return nil
  }
  var generatedNames: Set<String> = ["_hasJSMembers", "_decorateView"]
  if jsNameArgument(of: viewAttribute) != nil {
    generatedNames.insert("_jsName")
  }
  if generatedNames.contains(name) {
    return .generated(name)
  }
  if declaredValueAndFunctionMemberNames(in: classDecl).contains(name) {
    return .declared(name)
  }
  return nil
}

/// The error for a property whose mutex would take the name of another member, on the name of the property.
private func mutexStorageNameCollisionDiagnostic(
  _ collision: MutexStorageNameCollision,
  of varDecl: VariableDeclSyntax,
  macroName: String
) -> Diagnostic {
  let binding = varDecl.bindings.first
  let propertyName = binding.map { withoutBackticks($0.pattern.trimmedDescription) } ?? ""
  let subject = macroName == "@ViewState" ? "view state" : "view"
  let id = macroName == "@ViewState" ? "viewstate-mutex-name-collision" : "expoview-mutex-name-collision"
  let message: String
  switch collision {
  case .declared(let name):
    message =
      "\(macroName) keeps the value of '\(propertyName)' in a mutex named '\(name)', but the \(subject) already has a member named '\(name)'. Rename the property or that member"
  case .generated(let name):
    message =
      "\(macroName) keeps the value of '\(propertyName)' in a mutex named '\(name)', but \(macroName) also generates a member named '\(name)' in the \(subject). Rename the property"
  }
  return Diagnostic(
    node: binding.map { Syntax($0.pattern) } ?? Syntax(varDecl),
    message: ViewMemberDiagnosticMessage(message, id: id)
  )
}

/// The `nonisolated(unsafe)` modifier of a stored `@JS` property of a view that the mutex could keep, or `nil`. The
/// binding reads and writes such a property on the JavaScript thread, and the view on the main thread, without a
/// lock, so `@JS` warns about it, with a Fix-It that removes `(unsafe)`.
internal func unsafeNonisolatedModifier(of varDecl: VariableDeclSyntax) -> DeclModifierSyntax? {
  guard isStoredVariable(varDecl),
    !isLazy(varDecl.modifiers),
    !varDecl.attributes.contains(where: hasGlobalActorShape),
    mutexStorageProblem(of: varDecl) == nil
  else {
    return nil
  }
  return varDecl.modifiers.first {
    $0.name.tokenKind == .keyword(.nonisolated) && $0.detail?.detail.text == "unsafe"
  }
}

/// Why `@ExpoView` can't bind a stored `@JS` property of a UIKit view. `@JS` reports it.
internal enum StoredViewPropertyProblem {
  /// The property has neither `nonisolated` nor `@JavaScriptActor`, so the view would use it on the main actor, and
  /// JavaScript on the JavaScript thread.
  case missingIsolation
  /// A `nonisolated` property that `@_MutexStored` can't keep in a mutex.
  case storage(MutexStorageProblem)
}

/// Why `@_MutexStored` can't keep a `nonisolated` stored property in a mutex.
internal enum MutexStorageProblem {
  /// The declaration has more than one property, or a tuple pattern, and each property needs its own mutex.
  case moreThanOneProperty
  /// The property is `weak` or `unowned`, and the mutex would keep a strong reference.
  case referenceOwnership
  /// The property has `willSet` or `didSet`, which the accessors of the mutex don't call.
  case observers
  /// The macro can't name the type of the mutex: the property has no type annotation and no literal initial value.
  case missingType
}

/// Why `@ExpoView` can't bind the stored `@JS` property of a UIKit view, or `nil` when it can, or when the property
/// isn't a stored `var` that the rules of `viewMemberAttribute(for:in:viewAttribute:)` cover. A `lazy` property, a property with a
/// global actor and a `nonisolated(unsafe)` property have their own rules.
internal func storedViewPropertyProblem(of varDecl: VariableDeclSyntax) -> StoredViewPropertyProblem? {
  guard isStoredVariable(varDecl),
    !isLazy(varDecl.modifiers),
    !varDecl.attributes.contains(where: hasGlobalActorShape)
  else {
    return nil
  }
  guard isNonisolated(varDecl.modifiers) else {
    return .missingIsolation
  }
  guard isCheckedNonisolated(varDecl.modifiers) else {
    return nil
  }
  return mutexStorageProblem(of: varDecl).map { .storage($0) }
}

/// Why `@_MutexStored` can't keep the stored property in a mutex, or `nil` when it can.
internal func mutexStorageProblem(of varDecl: VariableDeclSyntax) -> MutexStorageProblem? {
  guard varDecl.bindings.count == 1,
    let binding = varDecl.bindings.first,
    binding.pattern.is(IdentifierPatternSyntax.self)
  else {
    return .moreThanOneProperty
  }
  if varDecl.modifiers.contains(where: {
    $0.name.tokenKind == .keyword(.weak) || $0.name.tokenKind == .keyword(.unowned)
  }) {
    return .referenceOwnership
  }
  if binding.accessorBlock != nil {
    return .observers
  }
  if mutexStorageValueType(of: binding) == nil {
    return .missingType
  }
  return nil
}

/// The type of the value that `@_MutexStored` keeps in a mutex: the type annotation, or the type of a literal
/// initial value, such as `Double` for `= 1.0`. `nil` when the property has neither. An implicitly unwrapped
/// optional, `T!`, becomes `T?`, since `!` is valid only in the annotation of a declaration.
internal func mutexStorageValueType(of binding: PatternBindingSyntax) -> String? {
  return binding.typeAnnotation.map { expressionType($0.type.trimmedDescription) }
    ?? binding.initializer.flatMap { inferredLiteralType(of: $0.value) }
}

/// The global actor attribute of a property of a view, other than `@JavaScriptActor`, or `nil` when it has none. The
/// binding reads and writes the property on the JavaScript thread without `await`, so a property isolated to
/// another actor, such as `@MainActor`, can't be used there.
internal func nonJavaScriptActorGlobalActorAttribute(of varDecl: VariableDeclSyntax) -> AttributeSyntax? {
  for element in varDecl.attributes where hasGlobalActorShape(element) {
    guard let attribute = element.as(AttributeSyntax.self) else {
      continue
    }
    let name = attribute.attributeName.trimmedDescription
    if name != "JavaScriptActor" && !name.hasSuffix(".JavaScriptActor") {
      return attribute
    }
  }
  return nil
}

/// Whether the parameter takes a closure whose type isn't `@Sendable`, which `@JS` reports on a
/// view function or a `@MainActor` `@SharedObject` function.
internal func isNonSendableClosureParameter(_ parameter: FunctionParameterSyntax) -> Bool {
  guard let closure = JSClosureType(SpecifiedType(parameter.type).type) else {
    return false
  }
  return !closure.attributes.contains { expoAttributeName(of: $0) == "Sendable" }
}

private struct ViewMemberDiagnosticMessage: ExpoDiagnosticMessage {
  let message: String
  let id: String
  let severity: DiagnosticSeverity

  init(_ message: String, id: String, severity: DiagnosticSeverity = .error) {
    self.message = message
    self.id = id
    self.severity = severity
  }
}
