import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// Marker macro applied to the members of a module, shared object or JavaScript class that should be
/// exposed to JavaScript. `@ExpoModule`, `@SharedObject` and `@JSClass` discover declarations carrying
/// this attribute and bind each one directly into the JS object, with the decode-call-encode body
/// inlined into the binding; that part of the expansion lives in those macros.
///
/// On its own, `@JS` emits one thing: a never-called peer that asserts each type crossing the JS
/// boundary is convertible in the direction it travels — arguments are `JavaScriptDecodable`, return
/// values are `JavaScriptEncodable` (a settable property's value type is both). Because it's a
/// **peer** of the marked member, a non-conforming type produces a compile error located on the
/// user's own `@JS` declaration rather than on the enclosing `@ExpoModule`. The assertion mechanism
/// itself is shared (see `directionalConformanceAssertion`); `@JS` only supplies the boundary types,
/// split by direction, that it reads off the declaration. A member written in JavaScript, whose body is
/// only `#script("...")`, gets no assertion, since nothing converts its values (see `ScriptMacro`).
///
/// Usage:
///
///   @JS
///   func greet(name: String) -> String { ... }
///
///   @JS("doWork")
///   func performWork() async throws { ... }
///
///   @JS
///   var status: String { "ok" }
///
///   @JS(.cached)
///   var cacheDir: String { ... }
///
///   @JS(symbol: .iterator)
///   func makeIterator() -> JavaScriptObject { ... }
///
///   @JS(symbol: "app.id")
///   var id: String { ... }
public struct JSMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    diagnosePlacement(of: node, on: declaration, in: context)
    if isDisallowedViewStateMember(declaration, in: context) {
      return []
    }
    if let genericParameterClause = jsGenericParameterClause(of: declaration) {
      context.diagnose(
        Diagnostic(
          node: genericParameterClause,
          message: JSDiagnosticMessage(
            "A @JS function or initializer can't be generic: the binding decodes each argument and encodes the result by its static type, which a generic parameter doesn't have. Use a concrete type, a @Union of the types, or 'JavaScriptValue'",
            id: "js-generic-member",
            severity: .error
          )
        )
      )
      return []
    }
    if let genericWhereClause = jsGenericWhereClause(of: declaration) {
      context.diagnose(
        Diagnostic(
          node: genericWhereClause,
          message: JSDiagnosticMessage(
            "A @JS function or initializer can't have a 'where' clause: the binding calls the member from the class's unconditional decorator, which can't satisfy extra generic constraints",
            id: "js-generic-where-clause",
            severity: .error
          )
        )
      )
      return []
    }
    if diagnoseVariadicParameters(in: declaration, in: context) {
      return []
    }
    if diagnoseOpaqueSomeTypes(in: declaration, in: context) {
      return []
    }
    if let initDecl = declaration.as(InitializerDeclSyntax.self),
      diagnoseUnsupportedInitializer(initDecl, in: context)
    {
      return []
    }
    if let varDecl = declaration.as(VariableDeclSyntax.self),
      diagnoseUnsupportedProperty(varDecl, in: context)
    {
      return []
    }
    diagnoseNameArgument(of: node, on: declaration, in: context)
    diagnoseParameterSpecifiers(in: declaration, in: context)
    // A member written in JavaScript has no native binding: nothing converts its values, and the script
    // runs on the JavaScript thread. So the rules of native bindings don't apply, and it needs no
    // conformance assertion. Its types only feed `scan-exports`.
    if isScriptMember(declaration) {
      diagnoseScriptMemberOptions(of: node, on: declaration, in: context)
      diagnoseSymbolArgument(of: node, on: declaration, in: context)
      return []
    }
    diagnoseFreeFormTypes(in: declaration, in: context)
    diagnoseClosureTypes(in: declaration, in: context)
    if isInUIKitViewClass(context) {
      diagnoseViewFunction(of: node, on: declaration, in: context)
    } else {
      diagnoseConcurrentOption(of: node, on: declaration, in: context)
      diagnoseAsyncVariantOption(of: node, on: declaration, in: context)
      diagnoseCachedOption(of: node, on: declaration, in: context)
      diagnoseMainActorSharedObjectMember(of: node, on: declaration, in: context)
      diagnoseJavaScriptValuesOffThread(of: node, on: declaration, in: context)
      diagnoseRuntimeParameter(of: node, on: declaration, in: context)
    }
    diagnoseSymbolArgument(of: node, on: declaration, in: context)

    // In an `@ExpoModule`, `@SharedObject`, `@JSClass` or `@ExpoView` class, the class macro emits the
    // assertion instead: it sees the type aliases declared in the class body, which this macro can't (see
    // `TupleTypeAliases`).
    guard !isInBindingClass(context) else {
      return []
    }
    return jsConformanceAssertions(for: declaration)
  }
}

/// The conformance-assertion peers for a `@JS` member (one per binding for multi-binding properties),
/// empty when the member has no type to assert.
private func jsConformanceAssertions(for declaration: some DeclSyntaxProtocol) -> [DeclSyntax] {
  return boundaryMembers(of: declaration).compactMap { member in
    directionalConformanceAssertion(name: member.name, types: member.types, isStatic: member.isStatic)
  }
}

/// The conformance assertions of a `@JS` member, for an `@ExpoModule`, `@SharedObject` or `@JSClass`
/// class to fold into its `_assertTypesConformance()` (see `classConformanceAssertions`).
internal func jsConformanceAssertionBodies(for declaration: some DeclSyntaxProtocol) -> [MemberConformanceAssertion] {
  return boundaryMembers(of: declaration).compactMap { member in
    memberConformanceAssertion(name: member.name, types: member.types)
  }
}

/// The conformance assertions of a `@JS` function of a view, for `@ExpoView` to fold into its
/// `_assertTypesConformance()`. Each type is also asserted `Sendable`, since the arguments go to the main
/// actor and the result comes back to the JavaScript thread (see `viewMembers(of:viewAttribute:in:)`).
internal func viewFunctionConformanceAssertionBodies(
  for declaration: some DeclSyntaxProtocol
) -> [MemberConformanceAssertion] {
  return boundaryMembers(of: declaration).compactMap { member in
    let types = member.types.map {
      AssertedType(label: $0.label, type: $0.type, constraint: "\($0.constraint) & Sendable")
    }
    return memberConformanceAssertion(name: member.name, types: types)
  }
}

/// The global actor attribute of a function of a view, other than `@MainActor` and `@JavaScriptActor`, or `nil` when it
/// has none. The binding calls a function on the main actor, or on the JavaScript thread (see
/// `runsOnJavaScriptThread(_:)`), so a function isolated to another actor can't be called there.
internal func viewFunctionGlobalActorAttribute(of funcDecl: FunctionDeclSyntax) -> AttributeSyntax? {
  for element in funcDecl.attributes where hasGlobalActorShape(element) {
    guard let attribute = element.as(AttributeSyntax.self) else {
      continue
    }
    let name = attribute.attributeName.trimmedDescription
    if name != "MainActor" && name != "Swift.MainActor" && !isJavaScriptActorName(name) {
      return attribute
    }
  }
  return nil
}

/// Whether `@ExpoView` calls a `@JS` function of a view from the JavaScript thread instead of the main actor: it's
/// `nonisolated`, or it's isolated to `@JavaScriptActor`. `@ExpoView` binds it as a synchronous function, which runs on
/// the JavaScript thread and returns its result to JavaScript, or, when it's `async`, as an async function, which
/// returns a promise and calls the function from the JavaScript thread. As for an `async` function of a module, Swift
/// decides where the function continues. It follows the rules of a function of a module for the runtime parameter and
/// JavaScript values.
internal func runsOnJavaScriptThread(_ funcDecl: FunctionDeclSyntax) -> Bool {
  if funcDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.nonisolated) }) {
    return true
  }
  return funcDecl.attributes.contains { element in
    guard let attribute = element.as(AttributeSyntax.self) else {
      return false
    }
    return isJavaScriptActorName(attribute.attributeName.trimmedDescription)
  }
}

private func isJavaScriptActorName(_ name: String) -> Bool {
  return name == "JavaScriptActor" || name.hasSuffix(".JavaScriptActor")
}

/// True when the function takes or returns a JSI value that is valid only on the JavaScript thread (see
/// `firstJavaScriptThreadBoundType(in:)`), which a function of a view on the main actor can't.
internal func usesJavaScriptThreadBoundType(_ funcDecl: FunctionDeclSyntax) -> Bool {
  let parameterTypes = funcDecl.signature.parameterClause.parameters.map { SpecifiedType($0.type).type }
  let types = parameterTypes + (funcDecl.signature.returnClause.map { [$0.type] } ?? [])
  return types.contains { firstJavaScriptThreadBoundType(in: $0) != nil }
}

/// True when the function returns a JSI value that is valid only on the JavaScript thread, which an `async` function
/// can't, since it can resume on another thread.
internal func returnsJavaScriptThreadBoundType(_ funcDecl: FunctionDeclSyntax) -> Bool {
  guard let returnType = funcDecl.signature.returnClause?.type else {
    return false
  }
  return firstJavaScriptThreadBoundType(in: returnType) != nil
}

/// True when the member is declared directly in an `@ExpoModule`, `@SharedObject`, `@JSClass` or
/// `@ExpoView` class, whose macro binds it.
private func isInBindingClass(_ context: some MacroExpansionContext) -> Bool {
  return isBindingClass(context.lexicalContext.first) || isInUIKitViewClass(context)
}

/// True when the member is declared directly in an `@ExpoView` class, a UIKit view, whose macro binds its
/// `@JS` functions as view functions.
private func isInUIKitViewClass(_ context: some MacroExpansionContext) -> Bool {
  return isUIKitViewClass(context.lexicalContext.first)
}

/// The enclosing `@SharedObject` class when the member is declared directly inside one, or `nil`.
private func enclosingSharedObjectClass(_ context: some MacroExpansionContext) -> ClassDeclSyntax? {
  guard let classDecl = context.lexicalContext.first?.as(ClassDeclSyntax.self),
    classDecl.attributes.firstAttribute(named: "SharedObject") != nil
  else {
    return nil
  }
  return classDecl
}

/// True when `declaration` is a `static`/`class` member or initializer directly inside a `@SharedObject`
/// subclass of `ViewState<...>`, which `diagnosePlacement` already rejects and `JSClassExpansion` omits.
private func isDisallowedViewStateMember(
  _ declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) -> Bool {
  guard let classDecl = enclosingSharedObjectClass(context), inheritsFromViewState(classDecl) else {
    return false
  }
  if declaration.is(InitializerDeclSyntax.self) {
    return true
  }
  if let modifiers = declaration.asProtocol(WithModifiersSyntax.self)?.modifiers, isTypeLevel(modifiers) {
    return true
  }
  return false
}

/// True when `funcDecl` is directly inside a `@SharedObject` class and runs on `@MainActor`.
private func isMainActorSharedObjectFunc(
  _ funcDecl: FunctionDeclSyntax,
  in context: some MacroExpansionContext
) -> Bool {
  guard let classDecl = enclosingSharedObjectClass(context),
    !isDisallowedViewStateMember(funcDecl, in: context)
  else {
    return false
  }
  return isMainActorSharedObjectFunction(funcDecl, in: classDecl)
}

/// Reports `@SharedObject` member diagnostics specific to global-actor isolation:
/// - a `@JS` property explicitly isolated to a global actor other than `@JavaScriptActor` (with a Fix-It
///   that removes the attribute), since JavaScript property accessors run synchronously on the JS thread;
/// - a `@JS` initializer isolated to `@MainActor` (directly or inherited), since JavaScript `new` runs
///   synchronously on the JS thread;
/// - a non-`@Sendable` closure parameter on a `@MainActor` `@JS` function, since the binding creates the
///   closure on the JS thread and passes it to `@MainActor`.
private func diagnoseMainActorSharedObjectMember(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  guard let classDecl = enclosingSharedObjectClass(context),
    !isDisallowedViewStateMember(declaration, in: context)
  else {
    return
  }
  if let varDecl = declaration.as(VariableDeclSyntax.self),
    let attribute = nonJavaScriptActorGlobalActorAttribute(of: varDecl)
  {
    let name = attribute.attributeName.trimmedDescription
    context.diagnose(
      Diagnostic(
        node: attribute,
        message: JSDiagnosticMessage(
          "A @JS property of a @SharedObject class can't be isolated to '@\(name)': JavaScript reads and writes it synchronously on the JavaScript thread. Remove '@\(name)', or use a @JS function, which returns a promise",
          id: "js-sharedobject-property-global-actor",
          severity: .error
        ),
        fixIts: [
          FixIt(
            message: JSFixItMessage("Remove '@\(name)'", id: "js-sharedobject-remove-global-actor"),
            changes: removalChanges(of: attribute)
          )
        ]
      )
    )
    return
  }
  if let initDecl = declaration.as(InitializerDeclSyntax.self),
    isMainActorSharedObjectInitializer(initDecl, in: classDecl)
  {
    if let attribute = initDecl.attributes.first(where: isMainActorAttribute)?.as(AttributeSyntax.self) {
      let name = attribute.attributeName.trimmedDescription
      let isMainActorClass = isMainActorSharedObjectClass(classDecl)
      let remedy =
        isMainActorClass
        ? "Mark the initializer 'nonisolated' or '@JavaScriptActor' instead, or expose a static @JS factory function"
        : "Remove '@\(name)', or expose a static @JS factory function instead"
      let fixIts =
        isMainActorClass
        ? []
        : [
          FixIt(
            message: JSFixItMessage("Remove '@\(name)'", id: "js-sharedobject-init-remove-main-actor"),
            changes: removalChanges(of: attribute)
          )
        ]
      context.diagnose(
        Diagnostic(
          node: attribute,
          message: JSDiagnosticMessage(
            "A @JS initializer can't be isolated to '@\(name)': JavaScript constructs an instance synchronously on the JavaScript thread. \(remedy)",
            id: "js-sharedobject-main-actor-initializer",
            severity: .error
          ),
          fixIts: fixIts
        )
      )
    } else {
      context.diagnose(
        Diagnostic(
          node: node,
          message: JSDiagnosticMessage(
            "A @JS initializer can't inherit '@MainActor' from '\(classDecl.name.text)': JavaScript constructs an instance synchronously on the JavaScript thread. Mark the initializer 'nonisolated' or '@JavaScriptActor', or expose a static @JS factory function instead",
            id: "js-sharedobject-main-actor-initializer",
            severity: .error
          )
        )
      )
    }
    return
  }
  if let funcDecl = declaration.as(FunctionDeclSyntax.self),
    isMainActorSharedObjectFunction(funcDecl, in: classDecl)
  {
    let hint = javaScriptThreadHint(for: funcDecl)
    for parameter in funcDecl.signature.parameterClause.parameters where isNonSendableClosureParameter(parameter) {
      let parameterName = (parameter.secondName ?? parameter.firstName).text
      context.diagnose(
        Diagnostic(
          node: parameter.type,
          message: JSDiagnosticMessage(
            "The closure '\(parameterName)' of a '@MainActor' @JS function must be '@Sendable': the binding creates it on the JavaScript thread, and the function runs on the main actor. Mark its type '@Sendable'\(hint)",
            id: "js-main-actor-closure-sendable",
            severity: .error
          )
        )
      )
    }
  }
}

/// The remedy suffix for a synchronous `@MainActor` `@JS` function (on a view or `@SharedObject`) whose
/// signature requires the JavaScript thread. Empty for an `async` function because an `async` function can
/// still suspend and resume off the JavaScript thread even when marked `nonisolated` or `@JavaScriptActor`.
private func javaScriptThreadHint(for funcDecl: FunctionDeclSyntax) -> String {
  return funcDecl.signature.effectSpecifiers?.asyncSpecifier == nil
    ? ", or make the function 'nonisolated' or '@JavaScriptActor' to run it on the JavaScript thread"
    : ""
}

/// Reports a `@JS` attribute that no macro binds, so the member would be missing in JavaScript without
/// an error:
/// - on a declaration other than a function, property or initializer, such as a subscript;
/// - on a member of an extension, since `@ExpoModule`, `@SharedObject` and `@JSClass` read only the
///   class body;
/// - on a member of a type that isn't an `@ExpoModule`, `@SharedObject` or `@JSClass` class;
/// - on a `static` or `class` member of an `@ExpoModule` class, since JavaScript gets only the instance;
/// - on an initializer of an `@ExpoModule` class, since JavaScript doesn't construct a module;
/// - on a member of an `@ExpoView` SwiftUI view struct, since only a UIKit view binds its functions;
/// - on a property, an initializer or a `static` or `class` member of an `@ExpoView` class, since it binds
///   only the functions of the instance (see `viewMembers(of:viewAttribute:in:)`).
private func diagnosePlacement(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  guard
    declaration.is(FunctionDeclSyntax.self) || declaration.is(VariableDeclSyntax.self)
      || declaration.is(InitializerDeclSyntax.self)
  else {
    let kind = declaration.is(SubscriptDeclSyntax.self) ? "a subscript" : "this declaration"
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "@JS applies to a function, property or initializer, so \(kind) isn't bound to JavaScript. Expose a @JS function instead",
          id: "js-unsupported-declaration",
          severity: .error
        )
      )
    )
    return
  }
  if let extensionDecl = context.lexicalContext.first?.as(ExtensionDeclSyntax.self) {
    let typeName = extensionDecl.extendedType.trimmedDescription
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "A @JS member of an extension isn't bound to JavaScript: @ExpoModule, @SharedObject and @JSClass bind only the @JS members declared in the class body. Move the member into the declaration of '\(typeName)'",
          id: "js-in-extension",
          severity: .error
        )
      )
    )
    return
  }
  if let structDecl = context.lexicalContext.first?.as(StructDeclSyntax.self),
    structDecl.attributes.firstAttribute(named: "ExpoView") != nil
  {
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "A @JS member of the SwiftUI view '\(structDecl.name.text)' isn't bound to JavaScript: a SwiftUI view struct is recreated on each update, so put @JS members on a @MainActor @SharedObject subclass of 'ViewState' and bind it with '@ExpoView<Props, State>'",
          id: "js-swiftui-view-member",
          severity: .error
        )
      )
    )
    return
  }
  if isInUIKitViewClass(context) {
    diagnoseViewMemberPlacement(of: node, on: declaration, in: context)
    return
  }
  if let enclosingType = context.lexicalContext.first, enclosingType.isProtocol(DeclGroupSyntax.self),
    !isInBindingClass(context)
  {
    let typeName = enclosingType.asProtocol(NamedDeclSyntax.self).map { "'\($0.name.text)'" } ?? "this type"
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "A @JS member of \(typeName) isn't bound to JavaScript: only an @ExpoModule, @SharedObject or @JSClass class binds its @JS members. Add one of these macros to \(typeName), or move the member into such a class",
          id: "js-outside-binding-class",
          severity: .error
        )
      )
    )
    return
  }
  if let modifiers = declaration.asProtocol(WithModifiersSyntax.self)?.modifiers, isTypeLevel(modifiers),
    let classDecl = context.lexicalContext.first?.as(ClassDeclSyntax.self),
    classDecl.attributes.firstAttribute(named: "ExpoModule") != nil
  {
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "A @JS member of an @ExpoModule class can't be 'static' or 'class': JavaScript gets one module object, and @ExpoModule binds the members of the instance to it. Make the member an instance member",
          id: "js-module-static-member",
          severity: .error
        )
      )
    )
    return
  }
  if let initDecl = declaration.as(InitializerDeclSyntax.self),
    let classDecl = context.lexicalContext.first?.as(ClassDeclSyntax.self),
    classDecl.attributes.firstAttribute(named: "ExpoModule") != nil
  {
    let jsAttribute = initDecl.attributes.firstAttribute(named: "JS") ?? node
    let fixIts =
      isSeparatedByNewlineFromNextOriginalToken(jsAttribute)
      ? [
        FixIt(
          message: JSFixItMessage("Remove '@JS'", id: "js-remove-attribute"),
          changes: removalChanges(of: jsAttribute)
        )
      ]
      : []
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "@JS on an initializer of an @ExpoModule class isn't bound to JavaScript: JavaScript doesn't construct a module, it gets the instance that the app context creates. Remove @JS, or construct a @JSClass or @SharedObject class from JavaScript instead",
          id: "js-module-initializer",
          severity: .error
        ),
        fixIts: fixIts
      )
    )
    return
  }
  if let classDecl = enclosingSharedObjectClass(context), inheritsFromViewState(classDecl) {
    if let modifiers = declaration.asProtocol(WithModifiersSyntax.self)?.modifiers, isTypeLevel(modifiers) {
      context.diagnose(
        Diagnostic(
          node: node,
          message: JSDiagnosticMessage(
            "A @JS member of a 'ViewState' subclass can't be 'static' or 'class': a SwiftUI view binds only the instance members of its state onto the view ref. Make it an instance member, or move it to the module",
            id: "js-viewstate-static-member",
            severity: .error
          )
        )
      )
      return
    }
    if let initDecl = declaration.as(InitializerDeclSyntax.self) {
      let jsAttribute = initDecl.attributes.firstAttribute(named: "JS") ?? node
      let fixIts =
        isSeparatedByNewlineFromNextOriginalToken(jsAttribute)
        ? [
          FixIt(
            message: JSFixItMessage("Remove '@JS'", id: "js-remove-attribute"),
            changes: removalChanges(of: jsAttribute)
          )
        ]
        : []
      context.diagnose(
        Diagnostic(
          node: node,
          message: JSDiagnosticMessage(
            "@JS on an initializer of a 'ViewState' subclass isn't bound to JavaScript: React creates the view's state with 'init()' when the view mounts, so JavaScript doesn't construct it. Remove @JS",
            id: "js-viewstate-initializer",
            severity: .error
          ),
          fixIts: fixIts
        )
      )
    }
  }
}

/// Reports a `@JS` member of an `@ExpoView` class that `@ExpoView` doesn't bind. It binds the instance functions,
/// which JavaScript calls on the host instance of one mounted view and which return a promise when they run on the
/// main actor, and the instance properties, which JavaScript reads and writes synchronously on the JavaScript thread
/// (see `viewMembers(of:viewAttribute:in:)`). It also warns about a `nonisolated(unsafe)` stored
/// property, which the view and JavaScript use without a lock.
private func diagnoseViewMemberPlacement(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  let message: String
  let id: String
  var severity = DiagnosticSeverity.error
  var diagnosticNode = Syntax(node)
  var fixIts: [FixIt] = []
  if let modifiers = declaration.asProtocol(WithModifiersSyntax.self)?.modifiers, isTypeLevel(modifiers) {
    message =
      "A @JS member of a view can't be 'static' or 'class': JavaScript uses the members of a view on one mounted view. Make it an instance member, or move it to the module"
    id = "js-view-static-member"
  } else if declaration.is(InitializerDeclSyntax.self) {
    message =
      "@JS on an initializer of a view isn't bound to JavaScript: React creates the view when it mounts the component, so JavaScript doesn't construct it. Remove @JS"
    id = "js-view-initializer"
  } else if let varDecl = declaration.as(VariableDeclSyntax.self) {
    if isLazy(varDecl.modifiers) {
      message =
        "A @JS property of a view can't be 'lazy': JavaScript reads the value from the mounted view each time, so it can't keep the first value. Use a computed property or a stored property"
      id = "js-view-lazy-property"
    } else if hasCachedOption(node) {
      message =
        "'.cached' doesn't apply to a property of a view: the value comes from the mounted view, so JavaScript reads it each time. Remove '.cached'"
      id = "js-view-cached-property"
    } else if let attribute = nonJavaScriptActorGlobalActorAttribute(of: varDecl) {
      let name = attribute.attributeName.trimmedDescription
      message =
        "A @JS property of a view can't be isolated to '@\(name)': JavaScript reads and writes it synchronously on the JavaScript thread. Remove '@\(name)', or use a @JS function, which returns a promise"
      id = "js-view-property-global-actor"
      diagnosticNode = Syntax(attribute)
      fixIts = [
        FixIt(
          message: JSFixItMessage("Remove '@\(name)'", id: "js-view-remove-global-actor"),
          changes: removalChanges(of: attribute)
        )
      ]
    } else if let problem = storedViewPropertyProblem(of: varDecl) {
      (message, id, fixIts) = storedViewPropertyDiagnostic(for: problem, of: varDecl)
    } else if let modifier = unsafeNonisolatedModifier(of: varDecl), let detail = modifier.detail {
      message =
        "A stored @JS property of a view with 'nonisolated(unsafe)' has no lock: JavaScript reads and writes it on the JavaScript thread, and the view uses it on the main thread, so a data race can occur. Remove '(unsafe)', and @ExpoView keeps the value in a mutex"
      id = "js-view-unsafe-property"
      severity = .warning
      diagnosticNode = Syntax(modifier)
      let range = detail.positionAfterSkippingLeadingTrivia..<detail.endPositionBeforeTrailingTrivia
      fixIts = [
        FixIt(
          message: JSFixItMessage("Remove '(unsafe)'", id: "js-view-remove-unsafe"),
          changes: [.replaceText(range: range, with: "", in: Syntax(modifier))]
        )
      ]
    } else {
      return
    }
  } else {
    return
  }
  context.diagnose(
    Diagnostic(
      node: diagnosticNode,
      message: JSDiagnosticMessage(message, id: id, severity: severity),
      fixIts: fixIts
    )
  )
}

/// The message, the id and the Fix-Its of the error for a stored property of a view that `@ExpoView` can't bind (see
/// `storedViewPropertyProblem(of:)`). A property that is neither `nonisolated` nor `@JavaScriptActor` gets a Fix-It
/// for each one, but the one for `nonisolated` only when the mutex can keep the property.
private func storedViewPropertyDiagnostic(
  for problem: StoredViewPropertyProblem,
  of varDecl: VariableDeclSyntax
) -> (message: String, id: String, fixIts: [FixIt]) {
  switch problem {
  case .missingIsolation:
    var fixIts: [FixIt] = []
    if mutexStorageProblem(of: varDecl) == nil {
      fixIts.append(insertNonisolatedFixIt(for: varDecl))
    }
    fixIts.append(insertJavaScriptActorFixIt(for: varDecl))
    return (
      "A stored @JS property of a view must be 'nonisolated' or '@JavaScriptActor': JavaScript reads and writes it on the JavaScript thread, and the view uses it on the main thread. Mark it 'nonisolated' to share it with the view through a mutex, or isolate it to '@JavaScriptActor' when only JavaScript uses it",
      "js-view-stored-property-isolation",
      fixIts
    )
  case .storage(.moreThanOneProperty):
    return (
      "Declare each 'nonisolated' stored @JS property of a view on its own: @ExpoView keeps the value of each one in its own mutex",
      "js-view-nonisolated-property-count",
      []
    )
  case .storage(.referenceOwnership):
    return (
      "A 'nonisolated' stored @JS property of a view can't be 'weak' or 'unowned': @ExpoView keeps its value in a mutex, which would keep a strong reference. Make the reference strong, or isolate the property to '@JavaScriptActor' instead of 'nonisolated'",
      "js-view-nonisolated-property-ownership",
      []
    )
  case .storage(.observers):
    return (
      "A 'nonisolated' stored @JS property of a view can't have 'willSet' or 'didSet': @ExpoView keeps its value in a mutex, and the accessors of the mutex don't call observers. Remove them, or use a computed property that reads and writes a 'Mutex'",
      "js-view-nonisolated-property-observers",
      []
    )
  case .storage(.missingType):
    return (
      "A 'nonisolated' stored @JS property of a view needs a type annotation, such as ': Double': @ExpoView keeps its value in a mutex of that type, and it can read the type only from an annotation or a literal initial value",
      "js-view-nonisolated-property-type",
      []
    )
  }
}

/// The Fix-It that marks a stored property of a view `nonisolated`, just before `var`, after the other modifiers.
private func insertNonisolatedFixIt(for varDecl: VariableDeclSyntax) -> FixIt {
  let position = varDecl.bindingSpecifier.positionAfterSkippingLeadingTrivia
  return FixIt(
    message: JSFixItMessage("Mark the property 'nonisolated'", id: "js-view-insert-nonisolated"),
    changes: [.replaceText(range: position..<position, with: "nonisolated ", in: Syntax(varDecl))]
  )
}

/// The Fix-It that isolates a stored property of a view to `@JavaScriptActor`, after the other attributes, just before
/// the modifiers or `var`.
private func insertJavaScriptActorFixIt(for varDecl: VariableDeclSyntax) -> FixIt {
  let token = varDecl.modifiers.first?.name ?? varDecl.bindingSpecifier
  let position = token.positionAfterSkippingLeadingTrivia
  return FixIt(
    message: JSFixItMessage("Isolate the property to '@JavaScriptActor'", id: "js-view-insert-javascript-actor"),
    changes: [.replaceText(range: position..<position, with: "@JavaScriptActor ", in: Syntax(varDecl))]
  )
}

/// Reports what a `@JS` function of an `@ExpoView` class can't have. No function of a view can take `.concurrent`,
/// `.withAsync`, or another global actor than `@MainActor` and `@JavaScriptActor`. A function on the main actor binds
/// as an async function that calls it there (see `viewMembers(of:viewAttribute:in:)`), so it can't take the
/// JavaScript runtime, a closure that isn't `@Sendable`, or a JSI value that is valid only on the JavaScript thread.
/// `_assertTypesConformance()` checks that its other types are `Sendable`, but a closure type has no conformance to
/// assert. A function on the JavaScript thread (see `runsOnJavaScriptThread(_:)`) follows the rules of a function of a
/// module.
private func diagnoseViewFunction(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  guard let funcDecl = declaration.as(FunctionDeclSyntax.self) else {
    return
  }
  if let attribute = viewFunctionGlobalActorAttribute(of: funcDecl) {
    let name = attribute.attributeName.trimmedDescription
    context.diagnose(
      Diagnostic(
        node: attribute,
        message: JSDiagnosticMessage(
          "A function of a view runs on the main actor, or on the JavaScript thread when it's 'nonisolated' or '@JavaScriptActor', so it can't be isolated to '@\(name)'. Remove '@\(name)', or move the function to the module",
          id: "js-view-global-actor",
          severity: .error
        ),
        fixIts: [
          FixIt(
            message: JSFixItMessage("Remove '@\(name)'", id: "js-view-remove-global-actor"),
            changes: removalChanges(of: attribute)
          )
        ]
      )
    )
  }
  if hasOption(node, named: "concurrent", optionType: "JSOptions") {
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "'.concurrent' doesn't apply to a function of a view: the function runs on the main actor, or on the JavaScript thread when it's 'nonisolated' or '@JavaScriptActor'. Remove '.concurrent'",
          id: "js-view-concurrent",
          severity: .error
        )
      )
    )
  }
  if asyncVariantOption(of: node) != nil {
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "'.withAsync' doesn't apply to a function of a view: a function of a view returns a promise when it runs on the main actor or is 'async'. Remove '.withAsync'",
          id: "js-view-async-variant",
          severity: .error
        ),
        fixIts: removeAsyncVariantFixIt(from: node).map { [$0] } ?? []
      )
    )
  }
  if runsOnJavaScriptThread(funcDecl) {
    // The function runs on the JavaScript thread, as a function of a module does, so the same rules apply to the
    // runtime parameter and to JavaScript values. `.concurrent` and `.withAsync` are reported above, and their
    // reasons don't apply to a view.
    if !hasOption(node, named: "concurrent", optionType: "JSOptions"), asyncVariantOption(of: node) == nil {
      diagnoseJavaScriptValuesOffThread(of: node, on: declaration, in: context)
      diagnoseRuntimeParameter(of: node, on: declaration, in: context)
    }
    return
  }
  let hint = javaScriptThreadHint(for: funcDecl)
  for parameter in funcDecl.signature.parameterClause.parameters {
    if isRuntimeParameter(parameter) {
      context.diagnose(
        Diagnostic(
          node: parameter.type,
          message: JSDiagnosticMessage(
            "A function of a view can't take the JavaScript runtime: the function runs on the main actor, and the runtime can be used only on the JavaScript thread. Remove the parameter\(hint)",
            id: "js-view-runtime-parameter",
            severity: .error
          )
        )
      )
      continue
    }
    let parameterName = (parameter.secondName ?? parameter.firstName).text
    if let closure = JSClosureType(SpecifiedType(parameter.type).type),
      !closure.attributes.contains(where: { expoAttributeName(of: $0) == "Sendable" })
    {
      context.diagnose(
        Diagnostic(
          node: parameter.type,
          message: JSDiagnosticMessage(
            "The closure '\(parameterName)' of a function of a view must be '@Sendable': the binding creates it on the JavaScript thread, and the function runs on the main actor. Mark its type '@Sendable'\(hint)",
            id: "js-view-closure-sendable",
            severity: .error
          )
        )
      )
    }
    guard let found = firstJavaScriptThreadBoundType(in: SpecifiedType(parameter.type).type) else {
      continue
    }
    let relation = found.nested ? "contain" : "be"
    context.diagnose(
      Diagnostic(
        node: parameter.type,
        message: JSDiagnosticMessage(
          "'\(parameterName)' can't \(relation) a '\(found.name)' in a function of a view: the function runs on the main actor, and a JavaScript value is valid only on the JavaScript thread. Take a native type that the value decodes to, such as a @Record\(hint)",
          id: "js-view-javascript-value",
          severity: .error
        )
      )
    )
  }
  if let returnType = funcDecl.signature.returnClause?.type,
    let found = firstJavaScriptThreadBoundType(in: returnType)
  {
    let returned = found.nested ? "a type containing '\(found.name)'" : "a '\(found.name)'"
    context.diagnose(
      Diagnostic(
        node: returnType,
        message: JSDiagnosticMessage(
          "A function of a view can't return \(returned): the function runs on the main actor, and a JavaScript value is valid only on the JavaScript thread. Return a native type that encodes to JavaScript, such as a @Record\(hint)",
          id: "js-view-javascript-value",
          severity: .error
        )
      )
    )
  }
}

/// Reports variadic parameters (`T...`) on a `@JS` function or initializer. Returns true when any
/// diagnostic was emitted.
private func diagnoseVariadicParameters(
  in declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) -> Bool {
  let parameters: FunctionParameterListSyntax
  if let funcDecl = declaration.as(FunctionDeclSyntax.self) {
    parameters = funcDecl.signature.parameterClause.parameters
  } else if let initDecl = declaration.as(InitializerDeclSyntax.self) {
    parameters = initDecl.signature.parameterClause.parameters
  } else {
    return false
  }
  var diagnosed = false
  for parameter in parameters where parameter.ellipsis != nil {
    context.diagnose(
      Diagnostic(
        node: parameter,
        message: JSDiagnosticMessage(
          "A @JS function or initializer can't take a variadic parameter. Use an array instead",
          id: "js-variadic-parameter",
          severity: .error
        )
      )
    )
    diagnosed = true
  }
  return diagnosed
}

/// Reports opaque `some` types anywhere in a `@JS` function, initializer, or property signature.
/// Returns true when any diagnostic was emitted.
private func diagnoseOpaqueSomeTypes(
  in declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) -> Bool {
  var types: [TypeSyntax] = []
  if let funcDecl = declaration.as(FunctionDeclSyntax.self) {
    types = funcDecl.signature.parameterClause.parameters.map(\.type)
    if let returnType = funcDecl.signature.returnClause?.type {
      types.append(returnType)
    }
  } else if let initDecl = declaration.as(InitializerDeclSyntax.self) {
    types = initDecl.signature.parameterClause.parameters.map(\.type)
  } else if let varDecl = declaration.as(VariableDeclSyntax.self) {
    var seen: Set<SyntaxIdentifier> = []
    for binding in varDecl.bindings {
      if let type = resolvedTypeAnnotation(of: binding, in: varDecl)?.type,
        seen.insert(type.id).inserted
      {
        types.append(type)
      }
    }
  }
  var diagnosed = false
  for type in types {
    if let opaque = firstOpaqueSomeType(in: type) {
      context.diagnose(
        Diagnostic(
          node: opaque,
          message: JSDiagnosticMessage(
            "A @JS member can't use an opaque 'some' type: the binding decodes and encodes values by their concrete static type. Use a concrete type, a @Union, or 'JavaScriptValue'",
            id: "js-opaque-type",
            severity: .error
          )
        )
      )
      diagnosed = true
    }
  }
  return diagnosed
}

/// Member names accepted as an implicit-base member expression in `@JS`'s first argument position
/// (known `JSOptions` cases plus `Optional.none`, which behaves like `nil`).
private let knownJSOptionMembers: Set<String> = ["concurrent", "cached", "none"]

/// Reports a non-literal JS name argument on `@JS(...)` (such as a variable, constant, or interpolated
/// string), and any custom JS name on a `@JS` initializer (constructors always use the class's name).
private func diagnoseNameArgument(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  guard let args = node.arguments?.as(LabeledExprListSyntax.self),
    let first = args.first,
    first.label == nil
  else {
    return
  }
  let expression = first.expression
  if expression.is(NilLiteralExprSyntax.self) || expression.is(ArrayExprSyntax.self) {
    return
  }
  if let member = expression.as(MemberAccessExprSyntax.self),
    isOptionBase(member.base, optionType: "JSOptions"),
    member.base != nil || knownJSOptionMembers.contains(member.declName.baseName.text)
  {
    return
  }
  if let call = expression.as(FunctionCallExprSyntax.self),
    let member = call.calledExpression.as(MemberAccessExprSyntax.self),
    isOptionBase(member.base, optionType: "JSOptions"),
    member.declName.baseName.text == "withAsync"
  {
    return
  }
  if declaration.is(InitializerDeclSyntax.self) {
    context.diagnose(
      Diagnostic(
        node: expression,
        message: JSDiagnosticMessage(
          "A @JS initializer can't have a custom JavaScript name: JavaScript constructs an instance with 'new', using the class's name. Rename the class with @SharedObject(\"...\") or @JSClass(\"...\") instead",
          id: "js-name-on-initializer",
          severity: .error
        )
      )
    )
    return
  }
  if let literal = expression.as(StringLiteralExprSyntax.self), literalContent(of: literal) != nil {
    return
  }
  context.diagnose(
    Diagnostic(
      node: expression,
      message: JSDiagnosticMessage(
        "@JS name must be a string literal without interpolation: the macro reads the JavaScript name from the source, so it can't be a variable, a constant or an interpolated string",
        id: "js-name-literal",
        severity: .error
      )
    )
  )
}

/// Reports `@JS` initializers that can't be bound to a JavaScript constructor:
/// - a failable initializer (`init?` or `init!`), because `_constructInstance` returns `nil` to signal
///   that a class has no JavaScript constructor;
/// - an `async` initializer, because JavaScript `new` runs synchronously.
/// Returns true when any diagnostic was emitted.
private func diagnoseUnsupportedInitializer(
  _ initDecl: InitializerDeclSyntax,
  in context: some MacroExpansionContext
) -> Bool {
  var diagnosed = false
  if let optionalMark = initDecl.optionalMark {
    context.diagnose(
      Diagnostic(
        node: optionalMark,
        message: JSDiagnosticMessage(
          "A @JS initializer can't be failable: throw an error from a throwing initializer instead, since returning 'nil' can't be distinguished from a class without a JavaScript constructor",
          id: "js-failable-initializer",
          severity: .error
        )
      )
    )
    diagnosed = true
  }
  if let asyncSpecifier = initDecl.signature.effectSpecifiers?.asyncSpecifier {
    context.diagnose(
      Diagnostic(
        node: asyncSpecifier,
        message: JSDiagnosticMessage(
          "A @JS initializer can't be 'async': JavaScript constructors run synchronously. Expose a static async @JS factory function instead",
          id: "js-async-initializer",
          severity: .error
        )
      )
    )
    diagnosed = true
  }
  return diagnosed
}

/// Reports a `@JS` computed property whose `get` accessor is `async`, because JavaScript property
/// access runs synchronously. Returns true when any diagnostic was emitted.
private func diagnoseUnsupportedProperty(
  _ varDecl: VariableDeclSyntax,
  in context: some MacroExpansionContext
) -> Bool {
  var diagnosed = false
  for binding in varDecl.bindings {
    if let asyncSpecifier = asyncGetterSpecifier(binding) {
      context.diagnose(
        Diagnostic(
          node: asyncSpecifier,
          message: JSDiagnosticMessage(
            "A @JS property getter can't be 'async': JavaScript property access runs synchronously. Expose an async @JS function instead",
            id: "js-async-property",
            severity: .error
          )
        )
      )
      diagnosed = true
    }
  }
  return diagnosed
}

/// Emits the diagnostics for the `symbol:` argument of `@JS`, which binds the member under a symbol
/// (see `JSMemberKey`). The argument must be a case of `JavaScriptSymbol.WellKnown` or a string literal
/// that the macro can read, and an initializer can't take it, since a constructor has no key.
private func diagnoseSymbolArgument(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  guard let argument = symbolArgument(of: node) else {
    return
  }
  if declaration.is(InitializerDeclSyntax.self) {
    context.diagnose(
      Diagnostic(
        node: argument,
        message: JSDiagnosticMessage(
          "'symbol:' applies only to a @JS function or property: JavaScript constructs an instance with 'new', so an initializer isn't bound under a key",
          id: "js-symbol-on-initializer",
          severity: .error
        )
      )
    )
    return
  }
  if symbolKey(of: node) == nil {
    context.diagnose(
      Diagnostic(
        node: argument.expression,
        message: JSDiagnosticMessage(
          "'symbol:' takes a well-known symbol, such as '.iterator', or the registry key of 'Symbol.for' as a string literal, such as \"app.id\". The macro reads the argument from the source, so it can't be a variable, a constant or an interpolated string",
          id: "js-symbol-argument",
          severity: .error
        )
      )
    )
  }
}

/// Emits the diagnostic for `@JS(.concurrent)` on a member that can't take it. The option maps to
/// Swift's `@concurrent`, which requires an `async` function: a synchronous member has nowhere to
/// suspend, and a property or initializer can't be async at all. Diagnosing here points at the
/// user's own `@JS` attribute rather than at the `@concurrent` the module macro would attach.
private func diagnoseConcurrentOption(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  guard hasOption(node, named: "concurrent", optionType: "JSOptions") else {
    return
  }
  if let funcDecl = declaration.as(FunctionDeclSyntax.self) {
    guard funcDecl.signature.effectSpecifiers?.asyncSpecifier == nil else {
      return
    }
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "'.concurrent' needs an 'async' function: a synchronous @JS member runs on the JavaScript thread by definition. Mark the function 'async' to run its body off that thread",
          id: "js-concurrent-requires-async",
          severity: .error
        ),
        fixIts: [insertAsyncFixIt(for: funcDecl)]
      )
    )
    return
  }
  context.diagnose(
    Diagnostic(
      node: node,
      message: JSDiagnosticMessage(
        "'.concurrent' applies only to an 'async' @JS function, not to a property or initializer",
        id: "js-concurrent-requires-function",
        severity: .error
      )
    )
  )
}

/// Emits the diagnostics for `@JS(.withAsync("name"))` on a member that can't take it. The option
/// adds a promise-returning variant that calls the function on the concurrent pool, so it needs a
/// synchronous function without a global actor, and the variant's JavaScript name as a string literal.
private func diagnoseAsyncVariantOption(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  guard let option = asyncVariantOption(of: node) else {
    return
  }
  guard let funcDecl = declaration.as(FunctionDeclSyntax.self) else {
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "'.withAsync' applies only to a synchronous @JS function, not to a property or initializer",
          id: "js-async-variant-requires-function",
          severity: .error
        )
      )
    )
    return
  }
  if funcDecl.signature.effectSpecifiers?.asyncSpecifier != nil {
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "'.withAsync' adds a promise-returning variant to a synchronous function, and this function is already 'async'. Remove '.withAsync', and use '.concurrent' to run the function off the JavaScript thread",
          id: "js-async-variant-on-async-function",
          severity: .error
        ),
        fixIts: removeAsyncVariantFixIt(from: node).map { [$0] } ?? []
      )
    )
    return
  }
  for duplicate in asyncVariantOptions(of: node).dropFirst() {
    context.diagnose(
      Diagnostic(
        node: duplicate,
        message: JSDiagnosticMessage(
          "'.withAsync' can be listed only once: a function gets one promise-returning variant",
          id: "js-async-variant-duplicate",
          severity: .error
        )
      )
    )
  }
  if asyncVariantName(of: option) == nil {
    context.diagnose(
      Diagnostic(
        node: option,
        message: JSDiagnosticMessage(
          "'.withAsync' takes the JavaScript name of the variant as a string literal, for example '.withAsync(\"loadAsync\")'",
          id: "js-async-variant-name",
          severity: .error
        )
      )
    )
  }
  if let isolation = globalActorIsolation(of: funcDecl, in: context) {
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          isolation.enclosingTypeName.map {
            "'.withAsync' calls the function on the concurrent thread pool, so the function can't inherit '\(isolation.attribute)' from '\($0)'. Mark the function 'nonisolated'"
          }
            ?? "'.withAsync' calls the function on the concurrent thread pool, so the function can't be isolated to '\(isolation.attribute)'",
          id: "js-async-variant-isolated",
          severity: .error
        )
      )
    )
  }
}

/// Emits the diagnostic for `@JS(.cached)` on a member that can't take it. The getter of a `.cached`
/// property stores its first value as a data property on the JavaScript object (see `JSProperty`), so
/// the option needs a getter-only computed property:
/// - a function or an initializer has no value to store;
/// - a stored property, `let` or `var`, already has its value in Swift, and a `var` can change it;
/// - the setter of a settable property could never be called after the first read;
/// - a `lazy var` already stores its first value. Its Swift storage is what `.cached` avoids: two
///   runtimes on different threads can read it for the first time at once.
private func diagnoseCachedOption(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  guard hasCachedOption(node) else {
    return
  }
  let message: String
  let id: String
  if let varDecl = declaration.as(VariableDeclSyntax.self) {
    if isLazy(varDecl.modifiers) {
      message =
        "'.cached' applies only to a getter-only computed @JS property, and a 'lazy var' already stores its first value on the JavaScript object. Make the property computed, or remove '.cached'. A computed property has no storage that two runtimes on different threads could initialize at once"
      id = "js-cached-on-lazy-property"
    } else if varDecl.bindingSpecifier.tokenKind == .keyword(.let) || varDecl.bindings.contains(where: isStoredBinding)
    {
      message =
        "'.cached' applies only to a getter-only computed @JS property, not to a stored property. Make the property computed, or remove '.cached'"
      id = "js-cached-on-stored-property"
    } else if varDecl.bindings.contains(where: bindingIsSettable) {
      message =
        "'.cached' applies only to a getter-only computed @JS property: the first read replaces the property with a read-only value on the JavaScript object, so JavaScript can't call the setter. Remove the setter, or remove '.cached'"
      id = "js-cached-on-settable-property"
    } else {
      return
    }
  } else {
    message = "'.cached' applies only to a getter-only computed @JS property, not to a function or initializer"
    id = "js-cached-requires-property"
  }
  context.diagnose(Diagnostic(node: node, message: JSDiagnosticMessage(message, id: id, severity: .error)))
}

/// Reports the options and the parameter of a native binding on a member written in JavaScript (see
/// `isScriptMember`), where they don't apply:
/// - `.concurrent`, since the script runs on the JavaScript thread;
/// - `.withAsync`, since the script can return a promise itself;
/// - `.cached`, since the binding defines the script as the getter;
/// - a runtime parameter, since JavaScript calls the script directly and no binding passes the runtime;
/// - a default value, since no binding applies it, and the script gets `undefined` for an argument that
///   JavaScript leaves out;
/// - a parameter without a name, with a name that isn't a JavaScript identifier, or with a name that
///   JavaScript reserves, since the script reads each argument by the name of its parameter.
private func diagnoseScriptMemberOptions(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  if hasOption(node, named: "concurrent", optionType: "JSOptions") {
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "'.concurrent' doesn't apply to a @JS member written in JavaScript: the script runs on the JavaScript thread. Remove '.concurrent'",
          id: "script-member-concurrent",
          severity: .error
        )
      )
    )
  }
  if let option = asyncVariantOption(of: node) {
    context.diagnose(
      Diagnostic(
        node: option,
        message: JSDiagnosticMessage(
          "'.withAsync' doesn't apply to a @JS function written in JavaScript: the script can return a promise itself, and the script of an 'async' function is the body of an 'async function'. Remove '.withAsync'",
          id: "script-member-with-async",
          severity: .error
        )
      )
    )
  }
  if hasCachedOption(node) {
    context.diagnose(
      Diagnostic(
        node: node,
        message: JSDiagnosticMessage(
          "'.cached' applies only to a getter written in Swift, not to one written in JavaScript. Remove '.cached'",
          id: "script-member-cached",
          severity: .error
        )
      )
    )
  }
  if let varDecl = declaration.as(VariableDeclSyntax.self) {
    for binding in varDecl.bindings {
      guard case .accessors(let accessors) = binding.accessorBlock?.accessors else {
        continue
      }
      for accessor in accessors {
        if let parameter = accessor.parameters {
          diagnoseScriptParameterName(scriptParameterName(of: accessor), at: parameter.name, in: context)
        }
      }
    }
    return
  }
  guard let funcDecl = declaration.as(FunctionDeclSyntax.self) else {
    return
  }
  for parameter in funcDecl.signature.parameterClause.parameters {
    guard !isRuntimeParameter(parameter) else {
      context.diagnose(
        Diagnostic(
          node: parameter,
          message: JSDiagnosticMessage(
            "A @JS function written in JavaScript can't take the JavaScript runtime: JavaScript calls the script directly, so no binding passes the runtime. Remove the parameter",
            id: "script-member-runtime-parameter",
            severity: .error
          )
        )
      )
      continue
    }
    if let defaultValue = parameter.defaultValue {
      context.diagnose(
        Diagnostic(
          node: defaultValue,
          message: JSDiagnosticMessage(
            "A parameter of a @JS function written in JavaScript can't have a default value: JavaScript calls the script directly, so Swift never applies the default. Make the type optional, such as 'String?', and apply the default in the script",
            id: "script-member-default-value",
            severity: .error
          )
        )
      )
    }
    diagnoseScriptParameterName(
      scriptParameterName(of: parameter),
      at: parameter.secondName ?? parameter.firstName,
      in: context
    )
  }
}

/// Reports a parameter of a member written in JavaScript that the script can't read: one without a name,
/// one whose name isn't a JavaScript identifier, such as `` `my value` ``, and one whose name JavaScript
/// reserves, such as `delete`.
private func diagnoseScriptParameterName(
  _ name: String,
  at token: TokenSyntax,
  in context: some MacroExpansionContext
) {
  if name == "_" {
    context.diagnose(
      Diagnostic(
        node: token,
        message: JSDiagnosticMessage(
          "A parameter of a @JS function written in JavaScript needs a name: the script reads the argument by the name of its parameter. Name the parameter, such as '_ value: Int'",
          id: "script-member-unnamed-parameter",
          severity: .error
        )
      )
    )
  } else if !isJavaScriptIdentifier(name) {
    context.diagnose(
      Diagnostic(
        node: token,
        message: JSDiagnosticMessage(
          "'\(name)' can't name a parameter of a @JS member written in JavaScript, since it isn't a JavaScript identifier. Rename the parameter",
          id: "script-member-invalid-parameter",
          severity: .error
        )
      )
    )
  } else if javaScriptReservedWords.contains(name) {
    context.diagnose(
      Diagnostic(
        node: token,
        message: JSDiagnosticMessage(
          "'\(name)' can't name a parameter of a @JS member written in JavaScript, since JavaScript reserves the word. Rename the parameter",
          id: "script-member-reserved-parameter",
          severity: .error
        )
      )
    )
  }
}

/// The fix-it that removes the `.withAsync` option of an `async` function. It is offered only for one
/// option written as an argument of the attribute, not in an array literal. It is the only fix-it:
/// replacing the option with `.concurrent` would be an alternative, and `fix` skips a diagnostic with
/// alternatives.
private func removeAsyncVariantFixIt(from node: AttributeSyntax) -> FixIt? {
  let options = asyncVariantOptions(of: node)
  guard options.count == 1, let argument = options.first?.parent?.as(LabeledExprSyntax.self) else {
    return nil
  }
  return FixIt(
    message: JSFixItMessage("Remove '.withAsync'", id: "js-remove-async-variant"),
    changes: [.replace(oldNode: Syntax(node), newNode: Syntax(removingArgument(argument, from: node)))]
  )
}

/// The global actor a function is isolated to, written on the function itself or inherited from its
/// enclosing type, or `nil` when it has none or is `nonisolated`. `enclosingTypeName` is set when the
/// isolation is inherited.
private func globalActorIsolation(
  of funcDecl: FunctionDeclSyntax,
  in context: some MacroExpansionContext
) -> (attribute: String, enclosingTypeName: String?)? {
  if let attribute = funcDecl.attributes.first(where: hasGlobalActorShape) {
    return (attribute.trimmedDescription, nil)
  }
  if funcDecl.modifiers.contains(where: { $0.name.text == "nonisolated" }) {
    return nil
  }
  guard let enclosing = context.lexicalContext.first else {
    return nil
  }
  if let attribute = enclosing.asProtocol(WithAttributesSyntax.self)?.attributes.first(where: hasGlobalActorShape) {
    return (attribute.trimmedDescription, enclosing.asProtocol(NamedDeclSyntax.self)?.name.text)
  }
  return nil
}

/// The fix-it offered alongside the synchronous-function diagnostic: insert `async` into the
/// signature so `@JS(.concurrent)` becomes valid. The macro can't add the keyword itself (no macro
/// role rewrites the declaration it's attached to), but Xcode can apply this in one click.
///
/// `async` goes at the front of the effect specifiers, ahead of any `throws`, which is the only
/// order Swift accepts. When the signature has no effect specifiers yet, the new clause inherits
/// what the parameter clause had trailing it and the parameter clause is left with a single space,
/// so `() -> Int` becomes `() async -> Int` rather than `() async-> Int`.
private func insertAsyncFixIt(for funcDecl: FunctionDeclSyntax) -> FixIt {
  let signature = funcDecl.signature
  var newSignature = signature

  if var effectSpecifiers = signature.effectSpecifiers {
    effectSpecifiers.asyncSpecifier = .keyword(.async, trailingTrivia: .space)
    newSignature.effectSpecifiers = effectSpecifiers
  } else {
    newSignature.effectSpecifiers = FunctionEffectSpecifiersSyntax(
      asyncSpecifier: .keyword(.async, trailingTrivia: signature.parameterClause.trailingTrivia)
    )
    newSignature.parameterClause.trailingTrivia = .space
  }

  return FixIt(
    message: JSFixItMessage("Mark the function 'async'", id: "js-concurrent-insert-async"),
    changes: [.replace(oldNode: Syntax(signature), newNode: Syntax(newSignature))]
  )
}

/// The JSI types that own an engine value and release it wherever they are dropped. Such a value is
/// valid only on the JavaScript thread. `JavaScriptPromise` releases its value on the JavaScript
/// thread, and `JavaScriptRef` and `JavaScriptCallback` exist to carry a value across threads, so they
/// aren't listed.
private let javaScriptThreadBoundTypes: Set<String> = [
  "JavaScriptValue", "JavaScriptObject", "JavaScriptFunction", "JavaScriptArray", "JavaScriptArrayBuffer",
  "JavaScriptTypedArray", "JavaScriptBigInt", "JavaScriptWeakObject",
]

/// The first JSI thread-bound type found in `type`, walking through parentheses, specifiers,
/// optionals, arrays, dictionaries, sets and tuples, along with whether it appeared inside a
/// container or tuple. Arbitrary generic types (such as `JavaScriptRef<JavaScriptObject>`) are not
/// entered because they exist to carry a value across threads.
private func firstJavaScriptThreadBoundType(
  in type: TypeSyntax,
  nested: Bool = false
) -> (name: String, nested: Bool)? {
  let type = withoutParentheses(type)
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return firstJavaScriptThreadBoundType(in: attributed.baseType, nested: nested)
  }
  if let wrapped = optionalWrappedType(type) {
    return firstJavaScriptThreadBoundType(in: wrapped, nested: nested)
  }
  if let element = arrayElementType(type) {
    return firstJavaScriptThreadBoundType(in: element, nested: true)
  }
  if let dictTypes = dictionaryKeyValueTypes(type) {
    return firstJavaScriptThreadBoundType(in: dictTypes.key, nested: true)
      ?? firstJavaScriptThreadBoundType(in: dictTypes.value, nested: true)
  }
  if let element = setElementType(type) {
    return firstJavaScriptThreadBoundType(in: element, nested: true)
  }
  if let tuple = type.as(TupleTypeSyntax.self) {
    for element in tuple.elements {
      if let found = firstJavaScriptThreadBoundType(in: element.type, nested: true) {
        return found
      }
    }
    return nil
  }
  if let name = baseIdentifier(of: type), javaScriptThreadBoundTypes.contains(name) {
    return (name, nested)
  }
  return nil
}

/// Emits diagnostics for JSI thread-bound types that would cross off the JavaScript thread:
/// - parameters and return values of `@JS(.concurrent)` functions or `@JS(.withAsync("name"))`
///   functions, whose body runs on the concurrent thread pool;
/// - return values of `async` `@JS` functions, which can resume on another thread after an `await`
///   and hand the returned value back across threads to be encoded.
private func diagnoseJavaScriptValuesOffThread(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  guard let funcDecl = declaration.as(FunctionDeclSyntax.self) else {
    return
  }
  let isMainActorFunc = isMainActorSharedObjectFunc(funcDecl, in: context)
  let hint = javaScriptThreadHint(for: funcDecl)
  let offThreadParams: (subject: String, reason: String, remedy: String)?
  if hasOption(node, named: "concurrent", optionType: "JSOptions") {
    offThreadParams = (
      "in a '.concurrent' function",
      "'.concurrent' runs the body on the concurrent thread pool",
      ", or remove '.concurrent'"
    )
  } else if isMainActorFunc {
    offThreadParams = (
      "in a '@MainActor' @JS function",
      "the function runs on the main actor",
      hint
    )
  } else if asyncVariantOption(of: node) != nil {
    offThreadParams = (
      "in a '.withAsync' function",
      "the variant that '.withAsync' adds runs the function on the concurrent thread pool",
      ", or remove '.withAsync'"
    )
  } else {
    offThreadParams = nil
  }

  let nativeTypeExample = isMainActorFunc ? "a @Record" : "a @Record or [String: Any]"
  if let offThreadParams {
    for parameter in funcDecl.signature.parameterClause.parameters {
      guard let found = firstJavaScriptThreadBoundType(in: SpecifiedType(parameter.type).type) else {
        continue
      }
      let parameterName = (parameter.secondName ?? parameter.firstName).text
      let relation = found.nested ? "contain" : "be"
      context.diagnose(
        Diagnostic(
          node: parameter.type,
          message: JSDiagnosticMessage(
            "'\(parameterName)' can't \(relation) a '\(found.name)' \(offThreadParams.subject): \(offThreadParams.reason), and a JavaScript value is valid only on the JavaScript thread. Take a native type that the value decodes to, such as \(nativeTypeExample)\(offThreadParams.remedy)",
            id: "js-javascript-value-off-thread",
            severity: .error
          )
        )
      )
    }
  }

  guard let returnType = funcDecl.signature.returnClause?.type,
    let found = firstJavaScriptThreadBoundType(in: returnType)
  else {
    return
  }

  let returnSubject: String
  let reason: String
  let remedy: String
  if hasOption(node, named: "concurrent", optionType: "JSOptions") {
    returnSubject = "A '.concurrent' function"
    reason = "'.concurrent' runs the body on the concurrent thread pool"
    // Removing `.concurrent` still leaves an `async` function that can't return a JSI value.
    remedy = ""
  } else if isMainActorFunc {
    returnSubject = "A '@MainActor' @JS function"
    reason = "the function runs on the main actor"
    remedy = hint
  } else if funcDecl.signature.effectSpecifiers?.asyncSpecifier != nil {
    returnSubject = "An 'async' @JS function"
    reason = "an 'async' function can resume on another thread after an 'await'"
    remedy = ", or make the function synchronous"
  } else if asyncVariantOption(of: node) != nil {
    returnSubject = "A '.withAsync' function"
    reason = "the variant that '.withAsync' adds runs the function on the concurrent thread pool"
    remedy = ", or remove '.withAsync'"
  } else {
    return
  }

  let returned = found.nested ? "a type containing '\(found.name)'" : "a '\(found.name)'"
  context.diagnose(
    Diagnostic(
      node: returnType,
      message: JSDiagnosticMessage(
        "\(returnSubject) can't return \(returned): \(reason), and a JavaScript value is valid only on the JavaScript thread. Return a native type that encodes to JavaScript, such as \(nativeTypeExample)\(remedy)",
        id: "js-javascript-value-off-thread",
        severity: .error
      )
    )
  )
}

/// Emits the diagnostics for a parameter that takes the JavaScript runtime (see `isRuntimeParameter`).
/// The binding passes the runtime of the call, which can be used only on the JavaScript thread. So
/// the parameter must be:
/// - in a synchronous function or an initializer. An `async` function can resume on another thread
///   after an `await`: `@JavaScriptActor` runs a job on the thread that enqueues it, and doesn't move
///   it to the JavaScript thread. A `.concurrent` function and the variant that `.withAsync` adds run
///   on the concurrent thread pool;
/// - `borrowing`, so the body can't keep the runtime for later without an explicit `copy`;
/// - not optional, since the binding always has a runtime to pass;
/// - the last parameter, labeled `in` (or `runtime`), so every declaration reads the same and the JavaScript
///   arguments keep their order.
private func diagnoseRuntimeParameter(
  of node: AttributeSyntax,
  on declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  let parameters: FunctionParameterListSyntax
  if let funcDecl = declaration.as(FunctionDeclSyntax.self) {
    parameters = funcDecl.signature.parameterClause.parameters
    // `.concurrent` is checked first: its body never runs on the JavaScript thread, so making the
    // function synchronous doesn't help (a synchronous `.concurrent` function is an error too).
    let offThread: (reason: String, remedy: String)?
    if hasOption(node, named: "concurrent", optionType: "JSOptions") {
      offThread = ("'.concurrent' runs the body on the concurrent thread pool", "Remove the parameter")
    } else if isMainActorSharedObjectFunc(funcDecl, in: context) {
      offThread = ("the function runs on the main actor", "Remove the parameter\(javaScriptThreadHint(for: funcDecl))")
    } else if funcDecl.signature.effectSpecifiers?.asyncSpecifier != nil {
      offThread = (
        "an 'async' function can resume on another thread after an 'await'",
        "Remove the parameter, or make the function synchronous"
      )
    } else if asyncVariantOption(of: node) != nil {
      offThread = (
        "the variant that '.withAsync' adds runs the function on the concurrent thread pool",
        "Remove the parameter, or remove '.withAsync'"
      )
    } else {
      offThread = nil
    }
    if let offThread {
      for parameter in parameters where isRuntimeParameter(parameter) {
        context.diagnose(
          Diagnostic(
            node: parameter.type,
            message: JSDiagnosticMessage(
              "A @JS function can take the JavaScript runtime only when it's synchronous: \(offThread.reason), and the runtime can be used only on the JavaScript thread. \(offThread.remedy)",
              id: "js-runtime-parameter-async",
              severity: .error
            )
          )
        )
      }
      return
    }
  } else if let initDecl = declaration.as(InitializerDeclSyntax.self) {
    parameters = initDecl.signature.parameterClause.parameters
  } else {
    return
  }
  for (index, parameter) in parameters.enumerated() where isRuntimeParameter(parameter) {
    guard index == parameters.count - 1 else {
      context.diagnose(
        Diagnostic(
          node: parameter,
          message: JSDiagnosticMessage(
            "The JavaScript runtime must be the last parameter of a @JS function or initializer, and only one parameter can take it. Move it to the end as 'in runtime: borrowing JavaScriptRuntime'",
            id: "js-runtime-parameter-position",
            severity: .error
          )
        )
      )
      continue
    }
    // The errors and the docs name only `in`, which matches the JSI API, such as `encode(_:into:in:)`.
    // An escaped label (`` `in` ``) is the same label.
    if !runtimeParameterLabels.contains(withoutBackticks(parameter.firstName.text)) {
      context.diagnose(
        Diagnostic(
          node: parameter.firstName,
          message: JSDiagnosticMessage(
            "The parameter that takes the JavaScript runtime must be labeled 'in', as in 'in runtime: borrowing JavaScriptRuntime'",
            id: "js-runtime-parameter-label",
            severity: .error
          ),
          fixIts: [runtimeLabelFixIt(for: parameter)]
        )
      )
    }
    let specified = SpecifiedType(parameter.type)
    let wrapped = optionalWrappedType(specified.type)
    if let wrapped {
      context.diagnose(
        Diagnostic(
          node: specified.type,
          message: JSDiagnosticMessage(
            "The parameter that takes the JavaScript runtime can't be optional: the binding always passes the runtime of the call",
            id: "js-runtime-parameter-optional",
            severity: .error
          ),
          fixIts: [
            FixIt(
              message: JSFixItMessage("Remove the optional", id: "js-runtime-parameter-remove-optional"),
              changes: [
                .replace(
                  oldNode: Syntax(specified.type),
                  newNode: Syntax(
                    wrapped.trimmed
                      .with(\.leadingTrivia, specified.type.leadingTrivia)
                      .with(\.trailingTrivia, specified.type.trailingTrivia)
                  )
                )
              ]
            )
          ]
        )
      )
    }
    if specified.specifiers != ["borrowing"] {
      context.diagnose(
        Diagnostic(
          node: parameter.type,
          message: JSDiagnosticMessage(
            "The parameter that takes the JavaScript runtime must be 'borrowing': the runtime can be used only on the JavaScript thread, and a borrowed parameter can't be kept for later without an explicit 'copy'",
            id: "js-runtime-parameter-borrowing",
            severity: .error
          ),
          fixIts: [
            FixIt(
              message: JSFixItMessage("Mark the parameter 'borrowing'", id: "js-runtime-parameter-insert-borrowing"),
              changes: [
                .replace(
                  oldNode: Syntax(parameter.type),
                  newNode: Syntax(borrowingType(wrapped ?? specified.type, like: parameter.type))
                )
              ]
            )
          ]
        )
      )
    }
  }
}

/// The labels that the runtime parameter can have.
private let runtimeParameterLabels: Set<String> = ["in", "runtime"]

/// The fix-it that labels the runtime parameter `in`. It keeps the parameter name that the body uses, or
/// names the parameter `runtime` when it has no name.
private func runtimeLabelFixIt(for parameter: FunctionParameterSyntax) -> FixIt {
  var newParameter = parameter
  let name = parameter.secondName ?? (parameter.firstName.tokenKind == .wildcard ? nil : parameter.firstName)
  newParameter.firstName = .keyword(.in, leadingTrivia: parameter.firstName.leadingTrivia, trailingTrivia: .space)
  newParameter.secondName = name?.trimmed ?? .identifier("runtime")
  return FixIt(
    message: JSFixItMessage("Label the parameter 'in'", id: "js-runtime-parameter-label"),
    changes: [.replace(oldNode: Syntax(parameter), newNode: Syntax(newParameter))]
  )
}

/// The type `type` with the single specifier `borrowing`, with the trivia of `original`.
private func borrowingType(_ type: TypeSyntax, like original: TypeSyntax) -> TypeSyntax {
  let specifier = SimpleTypeSpecifierSyntax(specifier: .keyword(.borrowing, trailingTrivia: .space))
  let attributed = AttributedTypeSyntax(
    specifiers: [.simpleTypeSpecifier(specifier)],
    baseType: type.trimmed
  )
  return TypeSyntax(attributed)
    .with(\.leadingTrivia, original.leadingTrivia)
    .with(\.trailingTrivia, original.trailingTrivia)
}

/// Reports a function or constructor parameter whose specifier a decoded argument can't honor: an
/// `inout` parameter expects its writes to reach the caller, and an `isolated` one expects an actor,
/// while a `@JS` argument is a fresh value decoded from JavaScript. Ownership specifiers (`borrowing`,
/// `consuming`, `sending`) are fine: the binding passes the decoded value under whichever convention
/// the parameter asks for. The specifier is left off the decode and the assertion (see
/// `SpecifiedType`); a parameter reported here is also left out of the assertion.
private func diagnoseParameterSpecifiers(
  in declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  let parameters: FunctionParameterListSyntax
  if let funcDecl = declaration.as(FunctionDeclSyntax.self) {
    parameters = funcDecl.signature.parameterClause.parameters
  } else if let initDecl = declaration.as(InitializerDeclSyntax.self) {
    parameters = initDecl.signature.parameterClause.parameters
  } else {
    return
  }
  // The runtime parameter isn't decoded, and `diagnoseRuntimeParameter` requires it to be `borrowing`.
  for parameter in parameters where !isRuntimeParameter(parameter) {
    guard let specifier = SpecifiedType(parameter.type).unsupportedSpecifier else {
      continue
    }
    context.diagnose(
      Diagnostic(
        node: parameter.type,
        message: JSDiagnosticMessage(
          "A @JS parameter can't be '\(specifier)': its argument is a value decoded from JavaScript, which can't be written back or carry an isolation",
          id: "js-parameter-specifier",
          severity: .error
        )
      )
    )
  }
}

/// Emits the free-form (`Any`-bearing) diagnostics for a `@JS` declaration.
///
/// A type built from `Any`, arrays, `String`-keyed dictionaries and optionals converts through the
/// `JavaScriptValue` free-form methods in every position (see `FreeFormConversion`). That means:
/// - a free-form argument, return value or property needs no diagnostic: it decodes through
///   `decodeAny…` and encodes through `encodeAny…`;
/// - a type that holds `Any` in any other shape (`[Int: Any]`, `Set<[String: Any]>`) is an error in
///   every position, since the free-form methods never produce or accept it.
///
/// Types are matched on the type node, so the diagnostic points at the offending type in the user's
/// source. A closure type is left to `diagnoseClosureTypes`.
private func diagnoseFreeFormTypes(
  in declaration: some DeclSyntaxProtocol,
  in context: some MacroExpansionContext
) {
  var types: [TypeSyntax] = []
  if let funcDecl = declaration.as(FunctionDeclSyntax.self) {
    types = funcDecl.signature.parameterClause.parameters.map { SpecifiedType($0.type).type }
    if let returnType = funcDecl.signature.returnClause?.type {
      types.append(returnType)
    }
  } else if let initDecl = declaration.as(InitializerDeclSyntax.self) {
    // A constructor decodes its arguments exactly like a function and has no return value.
    types = initDecl.signature.parameterClause.parameters.map { SpecifiedType($0.type).type }
  } else if let varDecl = declaration.as(VariableDeclSyntax.self) {
    var seen: Set<SyntaxIdentifier> = []
    for binding in varDecl.bindings {
      if let type = resolvedTypeAnnotation(of: binding, in: varDecl)?.type,
        seen.insert(type.id).inserted
      {
        types.append(type)
      }
    }
  }

  for type in types
  where mentionsFreeFormAny(type) && !isConvertibleFreeFormType(type) && !containsFunctionType(type) {
    context.diagnose(
      Diagnostic(node: type, message: unconvertibleFreeFormError(for: type.trimmedDescription))
    )
  }
}

private func unconvertibleFreeFormError(for type: String) -> JSDiagnosticMessage {
  return JSDiagnosticMessage(
    "A @JS member can't use the type '\(type)': a type holding 'Any' converts to and from JavaScript only when it's built from 'Any', arrays, String-keyed dictionaries and optionals. Use one of those shapes, such as '[String: Any]', or 'JavaScriptValue' to keep the JavaScript value unconverted",
    id: "js-free-form-unsupported",
    severity: .error
  )
}

private struct JSDiagnosticMessage: ExpoDiagnosticMessage {
  let message: String
  let id: String
  let severity: DiagnosticSeverity

  init(_ message: String, id: String, severity: DiagnosticSeverity) {
    self.message = message
    self.id = id
    self.severity = severity
  }
}

private struct JSFixItMessage: FixItMessage {
  let message: String
  let fixItID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.fixItID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}

/// What an assertion needs about a `@JS` member: a name (which names the helper), the boundary types in
/// signature order, each with the protocol for the direction it travels and its argument label, and
/// whether the member is type-level. Arguments (and a settable property's incoming value) are decoded;
/// return values (and a property's outgoing value) are encoded, so each is asserted against the
/// protocol for its direction.
private struct BoundaryMember {
  let name: String
  /// The types crossing the boundary, in signature order.
  let types: [AssertedType]
  /// True for `static`/`class` members, so the peer is emitted in the same metatype context.
  let isStatic: Bool
}

/// Reads the boundary member off a `@JS` declaration, with each type's conversion direction. A function
/// contributes its parameter types (decodable) under their argument labels and its return type when
/// non-Void (encodable) under `returning`; an initializer contributes its parameter types; a property
/// contributes its value type, unlabeled, as decodable when settable (the setter) and as encodable (the
/// getter). Composed types (`[Int]`, `String?`,
/// …) are kept verbatim, their conditional conformances transitively constraining the elements. A type
/// that mentions `Any` is left out: it converts through the free-form methods, or is diagnosed by
/// `diagnoseFreeFormTypes`. Returns `nil` for declaration kinds `@JS` doesn't read types from, a
/// property whose type isn't spelled out (a syntactic macro can't recover it), or one whose type
/// mentions `Any`.
private func boundaryMembers(of declaration: some DeclSyntaxProtocol) -> [BoundaryMember] {
  if let funcDecl = declaration.as(FunctionDeclSyntax.self) {
    var types = argumentBoundaryTypes(of: funcDecl.signature.parameterClause.parameters)
    if let returnType = funcDecl.signature.returnClause?.type,
      !isVoidType(returnType) && !isNeverType(returnType) && !containsFunctionType(returnType)
        && !mentionsFreeFormAny(returnType)
    {
      types.append(
        AssertedType(
          label: "returning",
          type: returnType.trimmedDescription,
          constraint: javaScriptEncodableProtocolName
        )
      )
    }
    return [BoundaryMember(name: funcDecl.name.text, types: types, isStatic: isTypeLevel(funcDecl.modifiers))]
  }

  if let initDecl = declaration.as(InitializerDeclSyntax.self) {
    // A constructor decodes its arguments like a function does, and the instance it returns isn't
    // encoded. The name is escaped because it also names the assertion's nested helper, and `init` is
    // a keyword.
    return [
      BoundaryMember(
        name: "`init`",
        types: argumentBoundaryTypes(of: initDecl.signature.parameterClause.parameters),
        isStatic: false
      )
    ]
  }

  if let varDecl = declaration.as(VariableDeclSyntax.self) {
    let isVar = varDecl.bindingSpecifier.tokenKind == .keyword(.var)
    let lazyVar = isLazy(varDecl.modifiers)
    let isStatic = isTypeLevel(varDecl.modifiers)
    return varDecl.bindings.compactMap { binding in
      guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self),
        let type = resolvedTypeAnnotation(of: binding, in: varDecl)?.type,
        !containsFunctionType(type),
        !mentionsFreeFormAny(type)
      else {
        return nil
      }
      // A `let`, a `lazy var`, or a `var` with no setter is read-only (encodable only). A settable
      // `var` is also decoded on write, so its value type is asserted in both directions. A type that
      // mentions `Any` converts through the free-form methods instead, so it isn't asserted at all.
      let typeText = type.trimmedDescription
      let isSettable = isVar && !lazyVar && bindingIsSettable(binding)
      let decodable = AssertedType(label: nil, type: typeText, constraint: javaScriptDecodableProtocolName)
      let encodable = AssertedType(label: nil, type: typeText, constraint: javaScriptEncodableProtocolName)
      return BoundaryMember(
        name: identifier.identifier.text,
        types: (isSettable ? [decodable] : []) + [encodable],
        isStatic: isStatic
      )
    }
  }

  return []
}

/// The boundary types of a function's or constructor's arguments, under their argument labels: an
/// argument is decoded from JS, and a closure argument instead contributes its parameter types (encoded
/// when native code calls it) and its return type (decoded).
private func argumentBoundaryTypes(of parameters: FunctionParameterListSyntax) -> [AssertedType] {
  // A closure argument moves data the other way: JS receives its parameters and returns its result.
  // A closure in any other position is diagnosed by `diagnoseClosureTypes` and left out here, since
  // its metatype isn't a valid expression in the assertion.
  var types: [AssertedType] = []
  // The runtime parameter takes no JavaScript argument, so nothing decodes into it.
  for parameter in parameters where !isRuntimeParameter(parameter) {
    let label = parameter.firstName.tokenKind == .wildcard ? nil : parameter.firstName.text
    // The specifier isn't part of the asserted type, and a parameter with one the binding can't honor
    // is reported by `diagnoseParameterSpecifiers` and not asserted.
    let specified = SpecifiedType(parameter.type)
    guard specified.unsupportedSpecifier == nil else {
      continue
    }
    guard let closure = JSClosureType(specified.type) else {
      if !containsFunctionType(specified.type) && !mentionsFreeFormAny(specified.type) {
        let type = specified.type.trimmedDescription
        types.append(AssertedType(label: label, type: type, constraint: javaScriptDecodableProtocolName))
      }
      continue
    }
    // A closure type that mentions `Any` is reported by `diagnoseClosureTypes` instead.
    for parameter in closure.parameters
    where !containsFunctionType(parameter.type) && !mentionsFreeFormAny(parameter.type) {
      let type = parameter.type.trimmedDescription
      types.append(AssertedType(label: label, type: type, constraint: javaScriptEncodableProtocolName))
    }
    let closureReturnType = closure.functionType.returnClause.type
    if let returnType = closure.returnType,
      !containsFunctionType(closureReturnType) && !mentionsFreeFormAny(closureReturnType)
    {
      types.append(AssertedType(label: label, type: returnType, constraint: javaScriptDecodableProtocolName))
    }
  }
  return types
}

/// True when a return clause is written as `Void` / `()` / `Swift.Void` (also in redundant
/// parentheses): nothing crosses the boundary, so it needs no conformance assertion. (A missing
/// return clause never reaches here: `returnClause` is `nil`.)
private func isVoidType(_ type: TypeSyntax) -> Bool {
  let text = withoutParentheses(type).trimmedDescription
  return text == "Void" || text == "()" || text == "Swift.Void"
}
