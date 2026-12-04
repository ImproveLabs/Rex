import ExpoModulesMacrosCore
import SwiftParser
import SwiftSyntax

/// Extracts the full JS-exported surface of every `@ExpoModule`, `@SharedObject`, `@JSClass`, `@Record`,
/// `@ExpoView`, and `@ViewProps` type: their `@JS` members, record properties, view props, and view
/// events. The deep counterpart to `DetectionVisitor`. Recognition is purely syntactic and re-reads
/// what the macros read (the macro target can't be imported), so it stays in step with `JSFunction` /
/// `JSProperty` / `JSConstructor` / `RecordProperty` / `validatedViewProps`.
///
/// Types nested in another type's body, or in a file-scope `extension`, are reported under their
/// qualified Swift name (`Options.Encoding`), so a ref to one can be resolved from the scope it is
/// written in. A type declared in a function body or a closure is local and is not reported.
///
/// Each declaration and member reports the platforms that build it (see `PlatformResolver`), and one
/// that no platform builds is not reported. `#if` is read only where the runtime sees what it holds:
/// around types, `@Event` members, and enum cases. `@ExpoModule`, `@SharedObject`, `@JSClass`,
/// `@Record`, `@Union`, and `@ViewProps` read only the members written directly in the type body, so `@JS`
/// members, record properties, union cases, and view props in a `#if` clause are never bound and are
/// not reported. An `@Event` expands on its own declaration, and the compiler reads enum cases itself.
final class SurfaceVisitor: SyntaxVisitor {
  private let file: String
  private let platformResolver: PlatformResolver
  private(set) var modules: [ExportedModule] = []
  private(set) var sharedObjects: [ExportedJSClass] = []
  private(set) var classes: [ExportedJSClass] = []
  private(set) var records: [ExportedRecord] = []
  private(set) var enums: [ExportedEnum] = []
  private(set) var unions: [ExportedUnion] = []
  private(set) var views: [ExportedView] = []
  /// The `@ViewProps` structs, which `ExportedSurface.joiningViewProps(_:)` copies into the views once
  /// every file has been walked.
  private(set) var viewProps: [ViewPropsDeclaration] = []
  /// The `@Event` members declared in `extension` blocks, which
  /// `ExportedSurface.joiningExtensionEvents(_:)` attaches to their target types once every file has
  /// been walked.
  private(set) var extensionEvents: [ExtensionEventsDeclaration] = []
  /// The classes without a macro that the surface reports, which a `@SharedObject` or `@JSClass` class
  /// can inherit through (see `ExportedSurface.mergingInheritedMembers(through:)`).
  private(set) var plainClasses: [PlainClassDeclaration] = []

  init(file: String, tree: SourceFileSyntax) {
    self.file = file
    self.platformResolver = PlatformResolver(tree: tree)
    super.init(viewMode: .sourceAccurate)
  }

  override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
    guard let scope = enclosingTypes(of: node) else {
      return .skipChildren
    }
    classify(node, name: node.name.identifierName, scope: scope)
    // The member walk reads the body itself; the children are visited only to find nested types.
    return .visitChildren
  }

  override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
    guard let scope = enclosingTypes(of: node) else {
      return .skipChildren
    }
    classify(node, name: node.name.identifierName, scope: scope)
    return .visitChildren
  }

  override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
    // No macro the surface reports applies to an actor, but its body can declare types that do.
    enclosingTypes(of: node) == nil ? .skipChildren : .visitChildren
  }

  override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
    guard let scope = enclosingTypes(of: node) else {
      return .skipChildren
    }
    // `@Event` is a standalone macro on its property, so events declared in an extension work at
    // runtime even though `@JS` members and record fields in extensions are not bound.
    let extPlatforms = platformResolver.platforms(of: node)
    if !extPlatforms.isEmpty, let targetName = spellingWithoutGenericArguments(of: node.extendedType) {
      var events: [ExportedEvent] = []
      for member in flattened(node.memberBlock.members) {
        guard let varDecl = member.decl.as(VariableDeclSyntax.self),
          varDecl.attributes.firstAttribute(named: DetectedMacro.js.rawValue) == nil,
          let attribute = varDecl.attributes.firstAttribute(named: DetectedMacro.event.rawValue)
        else {
          continue
        }
        let platforms = platformResolver.platforms(of: varDecl)
        guard !platforms.isEmpty else {
          continue
        }
        if let event = makeEvent(varDecl: varDecl, attribute: attribute, platforms: platforms) {
          events.append(event)
        }
      }
      if !events.isEmpty {
        extensionEvents.append(
          ExtensionEventsDeclaration(
            targetLookupName: targetName,
            scope: scope.joined(separator: "."),
            events: events
          )
        )
      }
    }
    return .visitChildren
  }

  // A type declared in a function or accessor body or in a closure is local and never reported, so
  // these are not walked.

  override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
    .skipChildren
  }

  override func visit(_ node: AccessorBlockSyntax) -> SyntaxVisitorContinueKind {
    .skipChildren
  }

  override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
    .skipChildren
  }

  /// The two kinds of enum the surface reports: a `@Union` by its attribute, an `Enumerable` enum by
  /// its conformance (core converts it with no macro involved, so there is no attribute to key on).
  ///
  /// `@Union` wins when a type carries both. Its cases hold payloads rather than raw values, so there
  /// would be nothing to report as an enum, and listing it in both arrays would describe two
  /// contradictory JS types for one declaration.
  override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
    guard let scope = enclosingTypes(of: node) else {
      return .skipChildren
    }
    let name = qualifiedName(node.name.identifierName, in: scope)
    let platforms = platformResolver.platforms(of: node)
    // An enum is often a namespace for other types, so its body is searched too, even when this
    // enum is not reported.
    guard !platforms.isEmpty else {
      return .visitChildren
    }

    if node.attributes.firstAttribute(named: DetectedMacro.union.rawValue) != nil {
      unions.append(
        ExportedUnion(
          name: name,
          members: collectUnionMembers(node.memberBlock.members),
          accessLevel: spelledAccessLevel(of: node.modifiers),
          platforms: platforms,
          file: file
        )
      )
    } else if inherits(from: enumerableConformanceName, in: node.inheritanceClause) {
      let rawType = rawValueType(of: node.inheritanceClause)
      enums.append(
        ExportedEnum(
          name: name,
          rawType: rawType,
          cases: collectEnumCases(node.memberBlock.members, rawType: rawType),
          accessLevel: spelledAccessLevel(of: node.modifiers),
          platforms: platforms,
          file: file
        )
      )
    }
    // An enum is often a namespace for other types, so its body is searched too.
    return .visitChildren
  }

  /// Routes a class or struct to the right collector based on which Expo macro it carries. A class
  /// carrying none of them is a plain class, which a `@SharedObject` or `@JSClass` class can inherit
  /// through, and a struct carrying none is ignored. The macros are mutually exclusive, so the first
  /// match wins; `@SharedObject` comes before `@JSClass`, as the macros treat a class with both.
  ///
  /// `name` is the declared name and `scope` the names of the types enclosing it. The reported `name`
  /// is qualified with the scope, while a default `jsName` is the declared name alone, as the macros
  /// spell it.
  private func classify(_ node: some DeclGroupSyntax, name: String, scope: [String]) {
    let qualified = qualifiedName(name, in: scope)
    let attributes = node.attributes
    let members = node.memberBlock.members
    let accessLevel = spelledAccessLevel(of: node.modifiers)
    let platforms = platformResolver.platforms(of: node)
    guard !platforms.isEmpty else {
      return
    }

    if node.is(ClassDeclSyntax.self),
      let attribute = attributes.firstAttribute(named: DetectedMacro.expoModule.rawValue)
    {
      // Only a file-scope module is reported. Autolinking registers no other (`DetectionVisitor`
      // reads file scope only), so a nested one never loads.
      guard scope.isEmpty else {
        return
      }
      let aliases = TupleTypeAliases(in: members, scope: qualified)
      let (functions, properties, events, _) = collectJSMembers(members, allowsTypeLevel: false)
      modules.append(
        ExportedModule(
          name: qualified,
          jsName: stringArgument(of: attribute) ?? name,
          functions: functions.map(aliases.resolving),
          properties: properties.map(aliases.resolving),
          events: events,
          // `jsName` is filled in by `ExportedSurface.resolvingRefs()`, since the `@SharedObject` or
          // `@JSClass` class can be declared in another file.
          classes: classListArgument(of: attribute, label: "classes").map {
            ExportedClass(name: $0, jsName: nil)
          },
          accessLevel: accessLevel,
          platforms: platforms,
          file: file
        )
      )
      return
    }

    // `@SharedObject` comes first: it reports a class that has both macros, and `@JSClass` adds nothing to it.
    let sharedObjectAttribute =
      node.is(ClassDeclSyntax.self) ? attributes.firstAttribute(named: DetectedMacro.sharedObject.rawValue) : nil
    let jsClassAttribute =
      node.is(ClassDeclSyntax.self) ? attributes.firstAttribute(named: DetectedMacro.jsClass.rawValue) : nil
    if let attribute = sharedObjectAttribute ?? jsClassAttribute {
      let isSharedObject = sharedObjectAttribute != nil
      let isViewState = isSharedObject && inheritsFromViewState(node)
      let isMainActorClass = isSharedObject && isMainActorSharedObjectClass(node)
      let aliases = TupleTypeAliases(in: members, scope: qualified)
      var (functions, properties, events, initializer) = collectJSMembers(
        members,
        allowsTypeLevel: !isViewState,
        allowsInitializer: !isViewState,
        allowsEvents: !isViewState,
        isSharedObject: isSharedObject,
        isMainActorClass: isMainActorClass
      )
      functions = functions.map(aliases.resolving)
      properties = properties.map(aliases.resolving)
      if let parameters = initializer?.parameters {
        initializer?.parameters = parameters.map(aliases.resolving)
      }
      let declaration = ExportedJSClass(
        name: qualified,
        jsName: stringArgument(of: attribute) ?? name,
        initializer: initializer,
        sharedRef: sharedRefSuperclass(of: node),
        functions: functions,
        properties: properties,
        events: events,
        accessLevel: accessLevel,
        platforms: platforms,
        file: file,
        declaredSuperclass: declaredSuperclass(of: node),
        ownNativeRefType: declaredNativeRefType(in: members)
      )
      if sharedObjectAttribute != nil {
        sharedObjects.append(declaration)
      } else {
        classes.append(declaration)
      }
      return
    }

    if attributes.firstAttribute(named: DetectedMacro.record.rawValue) != nil {
      records.append(
        ExportedRecord(
          name: qualified,
          properties: collectRecordProperties(members),
          accessLevel: accessLevel,
          platforms: platforms,
          file: file
        )
      )
      return
    }

    // `@ExpoView` applies to a class or a SwiftUI view struct, and needs the props type as its generic argument.
    if node.is(ClassDeclSyntax.self) || node.is(StructDeclSyntax.self),
      let attribute = attributes.firstAttribute(named: DetectedMacro.expoView.rawValue)
    {
      let genericArgs = genericArgumentTypes(of: attribute)
      guard let propsType = genericArgs.first else {
        return
      }
      // Only a file-scope view is reported, as `scan-packages` reports only those.
      guard scope.isEmpty else {
        return
      }
      // A UIKit view class takes one generic argument (`@ExpoView<Props>`); a SwiftUI struct takes one or two (`@ExpoView<Props, State>`).
      if node.is(ClassDeclSyntax.self), genericArgs.count > 1 {
        return
      }
      if node.is(StructDeclSyntax.self), genericArgs.count > 2 {
        return
      }
      let stateType = node.is(StructDeclSyntax.self) && genericArgs.count == 2 ? genericArgs[1] : nil
      // `props` and `events` are filled in by `ExportedSurface.joiningViewProps(_:)`, since the
      // `@ViewProps` struct can be declared in another file. For a SwiftUI view with a `ViewState`
      // subclass, `functions` and `properties` are filled in by `ExportedSurface.joiningViewStates(through:)`.
      views.append(
        ExportedView(
          name: qualified,
          jsName: stringArgument(of: attribute) ?? name,
          propsType: String(propsType.trimmedDescription.filter { $0 != "`" }),
          propsTypeLookupName: spellingWithoutGenericArguments(of: propsType),
          stateTypeLookupName: stateType.flatMap(spellingWithoutGenericArguments(of:)),
          functions: node.is(ClassDeclSyntax.self) ? collectViewFunctions(members) : [],
          properties: node.is(ClassDeclSyntax.self) ? collectViewProperties(members) : [],
          accessLevel: accessLevel,
          platforms: platforms,
          file: file
        )
      )
      return
    }

    // `@ViewProps` applies only to a struct.
    if node.is(StructDeclSyntax.self),
      let attribute = attributes.firstAttribute(named: DetectedMacro.viewProps.rawValue)
    {
      let (props, events) = collectViewProps(members)
      viewProps.append(
        ViewPropsDeclaration(
          name: qualified,
          props: props,
          events: events,
          platforms: platforms,
          baseLookupName: extendedPropsType(of: attribute)
        )
      )
      return
    }

    if node.is(ClassDeclSyntax.self) {
      plainClasses.append(
        PlainClassDeclaration(
          name: qualified,
          declaredSuperclass: declaredSuperclass(of: node),
          sharedRef: sharedRefSuperclass(of: node),
          ownNativeRefType: declaredNativeRefType(in: members),
          platforms: platforms
        )
      )
    }
  }

  /// The exported members of a module / shared-object body: `@JS` functions and properties, `@Event`
  /// events, and the single `@JS init` (`nil` when absent). `allowsTypeLevel` is `false` for
  /// `@ExpoModule` (which binds only instance members) and `true` for `@SharedObject` / `@JSClass`.
  private func collectJSMembers(
    _ members: MemberBlockItemListSyntax,
    allowsTypeLevel: Bool,
    allowsInitializer: Bool = true,
    allowsEvents: Bool = true,
    isSharedObject: Bool = false,
    isMainActorClass: Bool = false
  ) -> (
    functions: [ExportedFunction], properties: [ExportedProperty], events: [ExportedEvent],
    initializer: ExportedInitializer?
  ) {
    var functions: [ExportedFunction] = []
    var properties: [ExportedProperty] = []
    var events: [ExportedEvent] = []
    var initializer: ExportedInitializer?

    // The macros bind only the `@JS` members written directly in the body.
    let directMembers = Set(members.map(\.id))

    for member in flattened(members) {
      let decl = member.decl
      let platforms = platformResolver.platforms(of: decl)
      guard !platforms.isEmpty else {
        continue
      }

      if allowsEvents,
        let varDecl = decl.as(VariableDeclSyntax.self),
        varDecl.attributes.firstAttribute(named: DetectedMacro.js.rawValue) == nil,
        let attribute = varDecl.attributes.firstAttribute(named: DetectedMacro.event.rawValue)
      {
        if let event = makeEvent(varDecl: varDecl, attribute: attribute, platforms: platforms) {
          events.append(event)
        }
        continue
      }

      guard directMembers.contains(member.id) else {
        continue
      }

      if allowsInitializer,
        let initDecl = decl.as(InitializerDeclSyntax.self),
        initDecl.attributes.firstAttribute(named: DetectedMacro.js.rawValue) != nil
      {
        // Failable, async, generic, and `@MainActor` `@SharedObject` initializers are rejected by `@JS`
        // and left unbound.
        guard initDecl.optionalMark == nil,
          initDecl.signature.effectSpecifiers?.asyncSpecifier == nil,
          initDecl.genericParameterClause == nil,
          !(isSharedObject && isMainActorSharedObjectInitializer(initDecl, isMainActorClass: isMainActorClass))
        else {
          continue
        }
        // At most one `@JS init`; keep the first if a malformed source has more (the macro errors).
        if initializer == nil {
          initializer = ExportedInitializer(
            parameters: parameters(of: initDecl.signature.parameterClause),
            accessLevel: spelledAccessLevel(of: initDecl.modifiers),
            platforms: platforms
          )
        }
        continue
      }

      if let funcDecl = decl.as(FunctionDeclSyntax.self),
        let attribute = funcDecl.attributes.firstAttribute(named: DetectedMacro.js.rawValue)
      {
        // Generic functions, and `static`/`class` members on `@ExpoModule`, are rejected and left unbound.
        guard funcDecl.genericParameterClause == nil,
          allowsTypeLevel || !isTypeLevel(funcDecl.modifiers)
        else {
          continue
        }
        let isMainActor =
          isSharedObject
          && isMainActorSharedObjectFunction(funcDecl, attribute: attribute, isMainActorClass: isMainActorClass)
        if isMainActor && funcDecl.signature.parameterClause.parameters.contains(where: takesRuntime) {
          continue
        }
        functions.append(
          contentsOf: makeFunctions(
            funcDecl: funcDecl,
            attribute: attribute,
            platforms: platforms,
            isAlwaysAsync: isMainActor
          )
        )
        continue
      }

      if let varDecl = decl.as(VariableDeclSyntax.self),
        let attribute = varDecl.attributes.firstAttribute(named: DetectedMacro.js.rawValue)
      {
        guard allowsTypeLevel || !isTypeLevel(varDecl.modifiers),
          !hasAsyncGetter(varDecl),
          !(isSharedObject && hasNonJavaScriptActorGlobalActor(varDecl.attributes))
        else {
          continue
        }
        properties.append(contentsOf: makeProperties(varDecl: varDecl, attribute: attribute, platforms: platforms))
      }
    }

    return (functions, properties, events, initializer)
  }

  /// The `@JS` functions of an `@ExpoView` class that the macro binds as view functions: the instance functions
  /// written directly in the body, without `.concurrent` or `.withAsync`. A function on the main actor returns a
  /// promise in JavaScript and can't take the runtime parameter. The binding calls a `nonisolated` or
  /// `@JavaScriptActor` function from the JavaScript thread, as for a function of a module: it returns a promise only
  /// when it's `async`, and only a synchronous one can take the runtime parameter.
  private func collectViewFunctions(_ members: MemberBlockItemListSyntax) -> [ExportedFunction] {
    var functions: [ExportedFunction] = []
    for member in members {
      guard let funcDecl = member.decl.as(FunctionDeclSyntax.self),
        let attribute = funcDecl.attributes.firstAttribute(named: DetectedMacro.js.rawValue),
        funcDecl.genericParameterClause == nil,
        !isTypeLevel(funcDecl.modifiers),
        !hasOption(attribute, named: "concurrent", optionType: "JSOptions"),
        asyncVariantName(of: attribute) == nil
      else {
        continue
      }
      let runsOnJavaScriptThread = runsOnJavaScriptThread(funcDecl)
      let isAsync = funcDecl.signature.effectSpecifiers?.asyncSpecifier != nil
      if funcDecl.signature.parameterClause.parameters.contains(where: takesRuntime),
        !runsOnJavaScriptThread || isAsync
      {
        continue
      }
      let platforms = platformResolver.platforms(of: funcDecl)
      guard !platforms.isEmpty else {
        continue
      }
      functions.append(
        contentsOf: makeFunctions(
          funcDecl: funcDecl,
          attribute: attribute,
          platforms: platforms,
          isAlwaysAsync: !runsOnJavaScriptThread
        )
      )
    }
    return functions
  }

  /// The `@JS` properties of an `@ExpoView` class that the macro binds as synchronous properties: the instance
  /// properties written directly in the body, which aren't isolated to another global actor than `@JavaScriptActor`,
  /// aren't `lazy` or `.cached` and have no `async` getter.
  private func collectViewProperties(_ members: MemberBlockItemListSyntax) -> [ExportedProperty] {
    var properties: [ExportedProperty] = []
    for member in members {
      guard let varDecl = member.decl.as(VariableDeclSyntax.self),
        let attribute = varDecl.attributes.firstAttribute(named: DetectedMacro.js.rawValue),
        !hasNonJavaScriptActorGlobalActor(varDecl.attributes),
        !isTypeLevel(varDecl.modifiers),
        !varDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.lazy) }),
        !hasOption(attribute, named: "cached", optionType: "JSOptions"),
        !hasAsyncGetter(varDecl),
        !isUnboundStoredViewProperty(varDecl)
      else {
        continue
      }
      let platforms = platformResolver.platforms(of: varDecl)
      guard !platforms.isEmpty else {
        continue
      }
      properties.append(contentsOf: makeProperties(varDecl: varDecl, attribute: attribute, platforms: platforms))
    }
    return properties
  }

  /// Builds the `ExportedEvent` for an `@Event var`, applying the same checks
  /// `EventMacro.validatedEvent(of:on:)` does. A rejected declaration expands to no event, so
  /// reporting one would describe a surface that does not exist. `@JS` on the same property is
  /// caught by the caller, which skips properties that carry `@JS`.
  private func makeEvent(
    varDecl: VariableDeclSyntax,
    attribute: AttributeSyntax,
    platforms: [ExportedPlatform]
  ) -> ExportedEvent? {
    let isInline = hasOption(attribute, named: "inline", optionType: "EventOptions")
    let isBlocking = hasOption(attribute, named: "blocking", optionType: "EventOptions")
    guard varDecl.bindingSpecifier.tokenKind != .keyword(.let),
      !isTypeLevel(varDecl.modifiers),
      !(isInline && isBlocking),
      varDecl.bindings.count == 1,
      let binding = varDecl.bindings.first,
      let ident = binding.pattern.as(IdentifierPatternSyntax.self),
      binding.initializer == nil,
      binding.accessorBlock == nil,
      let functionType = underlyingFunctionType(of: binding.typeAnnotation?.type),
      functionType.effectSpecifiers?.asyncSpecifier == nil,
      isVoidEventReturn(functionType.returnClause.type),
      functionType.parameters.count <= 1
    else {
      return nil
    }
    if let parameter = functionType.parameters.first,
      parameter.ellipsis != nil || containsFunctionType(parameter.type)
        || isUnconvertibleFreeFormType(withoutSpecifiers(parameter.type))
    {
      return nil
    }
    let override = stringArgument(of: attribute)
    let dispatch: ExportedEventDispatch = isInline ? .inline : isBlocking ? .blocking : .scheduled
    let name = ident.identifier.identifierName
    return ExportedEvent(
      name: name,
      jsName: override ?? defaultEventName(for: name),
      payload: functionType.parameters.first.map { typeNode(from: $0.type) },
      dispatch: dispatch,
      accessLevel: spelledAccessLevel(of: varDecl.modifiers),
      platforms: platforms
    )
  }

  /// Builds the `ExportedFunction` entries for a `@JS func`: JS-name fallback, parameters, a `Void`
  /// return as `nil`, and the effect/static flags. A synchronous function with `.withAsync("name")`
  /// gets a second, `async` entry under that name, for the promise-returning variant the macro binds.
  /// `isAlwaysAsync` marks a function that returns a promise also when it's synchronous, as a view function does.
  private func makeFunctions(
    funcDecl: FunctionDeclSyntax,
    attribute: AttributeSyntax,
    platforms: [ExportedPlatform],
    isAlwaysAsync: Bool = false
  ) -> [ExportedFunction] {
    let effects = funcDecl.signature.effectSpecifiers
    let returnType = funcDecl.signature.returnClause?.type
    let isAsync = isAlwaysAsync || effects?.asyncSpecifier != nil
    let exportedParameters = parameters(of: funcDecl.signature.parameterClause)
    let returns = isVoidType(returnType) ? nil : returnType.map { typeNode(from: $0) }
    let makeFunction = { (jsName: String?, symbol: ExportedSymbol?, isAsync: Bool) in
      ExportedFunction(
        name: funcDecl.name.identifierName,
        jsName: jsName,
        symbol: symbol,
        parameters: exportedParameters,
        returns: returns,
        isAsync: isAsync,
        isThrowing: isThrowingClause(effects?.throwsClause),
        isStatic: isTypeLevel(funcDecl.modifiers),
        accessLevel: spelledAccessLevel(of: funcDecl.modifiers),
        platforms: platforms
      )
    }
    let symbol = symbolArgument(of: attribute)
    let jsName = symbol == nil ? stringArgument(of: attribute) ?? funcDecl.name.identifierName : nil
    let function = makeFunction(jsName, symbol, isAsync)
    // The macro binds no variant for an `async` function: it reports the option there instead. The
    // variant binds under its own name, also for a function bound under a symbol.
    guard !isAsync, let variantName = asyncVariantName(of: attribute) else {
      return [function]
    }
    return [function, makeFunction(variantName, nil, true)]
  }

  /// Builds the `ExportedProperty` entries for a `@JS var`/`let`. One declaration can introduce several
  /// bindings (`var a, b: Int`), so this returns an array. The value type is the annotation, else the
  /// literal default's inferred type, else `nil`.
  private func makeProperties(
    varDecl: VariableDeclSyntax,
    attribute: AttributeSyntax,
    platforms: [ExportedPlatform]
  ) -> [ExportedProperty] {
    let isLet = varDecl.bindingSpecifier.tokenKind == .keyword(.let)
    // A `lazy var` and a `.cached` property are read-only from JS, like a `let`: the macro binds them
    // getter-only, and the getter replaces the property with its first value.
    let cachesValue =
      varDecl.modifiers.contains { $0.name.tokenKind == .keyword(.lazy) }
      || hasOption(attribute, named: "cached", optionType: "JSOptions")
    let isStatic = isTypeLevel(varDecl.modifiers)
    let symbol = symbolArgument(of: attribute)
    let override = stringArgument(of: attribute)
    var result: [ExportedProperty] = []

    for binding in varDecl.bindings {
      guard let ident = binding.pattern.as(IdentifierPatternSyntax.self) else {
        continue
      }
      let name = ident.identifier.identifierName
      let annotation = resolvedTypeAnnotation(of: binding, in: varDecl)
      let type = valueTypeNode(annotation: annotation, initializer: binding.initializer?.value)
      result.append(
        ExportedProperty(
          name: name,
          jsName: symbol == nil ? override ?? name : nil,
          symbol: symbol,
          type: type,
          // A property with no known type cannot decode incoming JS values, so the macro binds it getter-only.
          isSettable: !cachesValue && type != nil && isSettable(binding: binding, isLet: isLet),
          isStatic: isStatic,
          // Only a stored property has an initializer; a computed one has none to report.
          defaultValue: binding.initializer?.value.trimmedDescription,
          accessLevel: spelledAccessLevel(of: varDecl.modifiers),
          platforms: platforms
        )
      )
    }
    return result
  }

  /// True when any binding of a variable declaration has an `async` getter, mirroring `JSMacro`
  /// and `ExpoModuleMacro` / `JSClassExpansion`, which reject and skip `get async` properties.
  private func hasAsyncGetter(_ varDecl: VariableDeclSyntax) -> Bool {
    return varDecl.bindings.contains { binding in
      guard case .accessors(let accessors) = binding.accessorBlock?.accessors else {
        return false
      }
      return accessors.contains {
        $0.accessorSpecifier.tokenKind == .keyword(.get) && $0.effectSpecifiers?.asyncSpecifier != nil
      }
    }
  }

  /// True when a binding is assignable from JS, mirroring the macro's `bindingIsSettable`: a `let` is
  /// never settable; a stored `var` is; a computed `var` is settable iff it declares `set`/`willSet`/
  /// `didSet` (a getter-only `var` is read-only).
  private func isSettable(binding: PatternBindingSyntax, isLet: Bool) -> Bool {
    if isLet {
      return false
    }
    guard let accessorBlock = binding.accessorBlock else {
      // Stored `var`, settable.
      return true
    }
    switch accessorBlock.accessors {
    case .accessors(let list):
      return list.contains { accessor in
        switch accessor.accessorSpecifier.tokenKind {
        case .keyword(.set), .keyword(.willSet), .keyword(.didSet):
          return true
        default:
          return false
        }
      }
    case .getter:
      // `var x: Int { ... }` shorthand getter, read-only.
      return false
    }
  }

  /// The `@Record` properties: every stored, non-excluded `var`/`let` binding, mirroring
  /// `RecordMacro.recordProperties`. Computed and modifier-excluded bindings are skipped, as is one
  /// whose type can't be determined (the macro would error, but the scan stays lenient).
  private func collectRecordProperties(_ members: MemberBlockItemListSyntax) -> [ExportedRecordProperty] {
    var properties: [ExportedRecordProperty] = []

    // `@Record` reads only the properties written directly in the body, so `#if` is not looked into.
    for member in members {
      guard let varDecl = member.decl.as(VariableDeclSyntax.self),
        !isExcludedByModifier(varDecl.modifiers, excludePrivateSet: false)
      else {
        continue
      }
      let platforms = platformResolver.platforms(of: varDecl)
      guard !platforms.isEmpty else {
        continue
      }
      for binding in varDecl.bindings {
        guard isStoredBinding(binding) else {
          continue
        }
        guard let ident = binding.pattern.as(IdentifierPatternSyntax.self) else {
          continue
        }
        let annotation = resolvedTypeAnnotation(of: binding, in: varDecl)
        if let annotation, isVoidType(annotation) {
          continue
        }
        guard let type = valueTypeNode(annotation: annotation, initializer: binding.initializer?.value) else {
          continue
        }
        properties.append(
          ExportedRecordProperty(
            name: ident.identifier.identifierName,
            type: type,
            isOptional: annotation.map { isOptionalType($0) } ?? false,
            defaultValue: binding.initializer?.value.trimmedDescription,
            accessLevel: spelledAccessLevel(of: varDecl.modifiers),
            platforms: platforms
          )
        )
      }
    }
    return properties
  }

  /// The value props and events of a `@ViewProps` struct, mirroring `validatedViewProps` in the macro:
  /// every binding of a `var` or `let` that no modifier excludes, except a computed one. A property
  /// with `willSet`/`didSet` or a `set` counts, as in the macro. A function-typed property is an event,
  /// and every other one a value prop.
  ///
  /// The scan stays lenient where the macro reports an error, and leaves out only what can't be
  /// described: a property whose type can't be determined, an optional function type, and an event
  /// that doesn't return `Void`. A value prop the macro rejects for another reason, such as a `let` or
  /// a missing default, is still reported.
  private func collectViewProps(
    _ members: MemberBlockItemListSyntax
  ) -> (props: [ExportedViewProp], events: [ExportedViewEvent]) {
    var props: [ExportedViewProp] = []
    var events: [ExportedViewEvent] = []

    // `@ViewProps` reads only the properties written directly in the body, so `#if` is not looked into.
    for member in members {
      guard let varDecl = member.decl.as(VariableDeclSyntax.self),
        !isExcludedByModifier(varDecl.modifiers)
      else {
        continue
      }
      let platforms = platformResolver.platforms(of: varDecl)
      guard !platforms.isEmpty else {
        continue
      }
      for binding in varDecl.bindings {
        if binding.accessorBlock != nil && !isSettable(binding: binding, isLet: false) {
          continue
        }
        guard let ident = binding.pattern.as(IdentifierPatternSyntax.self) else {
          continue
        }
        let name = ident.identifier.identifierName
        let annotation = resolvedTypeAnnotation(of: binding, in: varDecl)

        if let annotation, let functionType = viewEventFunctionType(of: annotation) {
          // An optional function type and a non-`Void` result are errors in the macro.
          guard !isOptionalEventType(annotation), isVoidEventReturn(functionType.returnClause.type) else {
            continue
          }
          let parameters = functionType.parameters
          events.append(
            ExportedViewEvent(
              name: name,
              payload: parameters.count == 1 ? parameters.first.map { typeNode(from: $0.type) } : nil,
              accessLevel: spelledAccessLevel(of: varDecl.modifiers),
              platforms: platforms
            )
          )
          continue
        }

        guard let type = valueTypeNode(annotation: annotation, initializer: binding.initializer?.value) else {
          continue
        }
        props.append(
          ExportedViewProp(
            name: name,
            type: type,
            defaultValue: binding.initializer?.value.trimmedDescription,
            accessLevel: spelledAccessLevel(of: varDecl.modifiers),
            platforms: platforms
          )
        )
      }
    }
    return (props, events)
  }

  /// The declared cases of an enum, in source order. One `case` declaration can introduce several
  /// cases (`case a, b`), so each element is read separately. A case carrying associated values is
  /// skipped: it has no raw value, so it can't cross the boundary as one.
  ///
  /// A `String`-backed case with no written value takes the case's own name, so those are filled in
  /// here and a `String`-backed enum reports a raw value on every case. `Int` is deliberately left
  /// alone: see `derivedStringRawValue(for:rawType:)`.
  private func collectEnumCases(
    _ members: MemberBlockItemListSyntax,
    rawType: TypeNode?
  ) -> [ExportedEnumCase] {
    var cases: [ExportedEnumCase] = []

    for member in flattened(members) {
      guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else {
        continue
      }
      let platforms = platformResolver.platforms(of: caseDecl)
      guard !platforms.isEmpty else {
        continue
      }
      for element in caseDecl.elements where element.parameterClause == nil {
        let name = element.name.identifierName
        cases.append(
          ExportedEnumCase(
            name: name,
            rawValue: writtenRawValue(of: element) ?? derivedStringRawValue(for: name, rawType: rawType),
            platforms: platforms
          )
        )
      }
    }
    return cases
  }

  /// The alternatives of a `@Union`, in declaration order (the decode depends on it). Skips the cases
  /// `UnionMacro.validatedUnion(of:)` rejects (no associated value, more than one, or a default), since
  /// those don't exist at runtime. The scanner never diagnoses, it just declines to report.
  ///
  /// A generic `@Union` is rejected wholesale by the macro but still reported, since the declaration
  /// names a type a consumer may meet.
  private func collectUnionMembers(_ members: MemberBlockItemListSyntax) -> [ExportedUnionMember] {
    var result: [ExportedUnionMember] = []

    // `@Union` reads only the cases written directly in the body, so `#if` is not looked into.
    for member in members {
      guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else {
        continue
      }
      let platforms = platformResolver.platforms(of: caseDecl)
      guard !platforms.isEmpty else {
        continue
      }
      for element in caseDecl.elements {
        guard let parameters = element.parameterClause?.parameters,
          parameters.count == 1, let parameter = parameters.first,
          parameter.defaultValue == nil,
          !isVoidType(parameter.type)
        else {
          continue
        }
        result.append(
          ExportedUnionMember(
            name: element.name.identifierName,
            type: typeNode(from: parameter.type),
            platforms: platforms
          )
        )
      }
    }
    return result
  }

  /// Projects a parameter clause into `ExportedParameter`s: label = first name, name = second (else
  /// first), `optional` when it has a default value or an optional type, and the default as written.
  /// A parameter that takes the JavaScript runtime (its type is written as `JavaScriptRuntime`) is left
  /// out: the binding passes the runtime itself, and JavaScript doesn't see the parameter.
  private func parameters(of clause: FunctionParameterClauseSyntax) -> [ExportedParameter] {
    clause.parameters.filter { !takesRuntime($0) }.map { parameter in
      let label = parameter.firstName.identifierName
      let name = parameter.secondName?.identifierName ?? label
      return ExportedParameter(
        label: label,
        name: name,
        type: typeNode(from: parameter.type),
        isOptional: parameter.defaultValue != nil || isOptionalType(parameter.type),
        defaultValue: parameter.defaultValue?.value.trimmedDescription
      )
    }
  }

  /// The names of the types enclosing a declaration, outermost first: empty at file scope, and `nil`
  /// when the declaration is local to a function body or a closure.
  ///
  /// File scope uses the same rule as `DetectionVisitor.isTopLevel`: the declaration's item sits in
  /// the source file's top-level item list, directly or through `#if` clauses. A member is reached
  /// from its type through `MemberBlockItemSyntax`, also directly or through `#if` clauses; an
  /// `extension` contributes its extended type as written (without backticks), so its spelling may
  /// already be qualified.
  private func enclosingTypes(of node: some SyntaxProtocol) -> [String]? {
    if let item = node.parent?.as(CodeBlockItemSyntax.self) {
      return isAtFileScope(item) ? [] : nil
    }
    guard let item = node.parent?.as(MemberBlockItemSyntax.self),
      let parent = declaration(owning: item),
      let scope = enclosingTypes(of: parent)
    else {
      return nil
    }
    if let decl = parent.as(ExtensionDeclSyntax.self) {
      // Without backticks, like every other reported name.
      return scope + [String(decl.extendedType.trimmedDescription.filter { $0 != "`" })]
    }
    // A class, struct, enum, or actor. A protocol body cannot declare types.
    guard !parent.is(ProtocolDeclSyntax.self), let decl = parent.asProtocol(NamedDeclSyntax.self) else {
      return nil
    }
    return scope + [decl.name.identifierName]
  }
}

/// True when a code block item is in the source file's top-level item list, directly or in a clause
/// of a top-level `#if`.
private func isAtFileScope(_ item: CodeBlockItemSyntax) -> Bool {
  guard let list = item.parent?.as(CodeBlockItemListSyntax.self) else {
    return false
  }
  if list.parent?.is(SourceFileSyntax.self) == true {
    return true
  }
  guard let ifConfigItem = enclosingIfConfig(of: list)?.parent?.as(CodeBlockItemSyntax.self) else {
    return false
  }
  return isAtFileScope(ifConfigItem)
}

/// The type or extension whose body holds a member, looking through the `#if` clauses the member may
/// be written in.
private func declaration(owning item: MemberBlockItemSyntax) -> Syntax? {
  guard let list = item.parent?.as(MemberBlockItemListSyntax.self) else {
    return nil
  }
  if let block = list.parent?.as(MemberBlockSyntax.self) {
    return block.parent
  }
  guard let ifConfigItem = enclosingIfConfig(of: list)?.parent?.as(MemberBlockItemSyntax.self) else {
    return nil
  }
  return declaration(owning: ifConfigItem)
}

/// The `#if` declaration whose clause holds `elements`, or `nil` when they are not in a clause.
private func enclosingIfConfig(of elements: some SyntaxProtocol) -> IfConfigDeclSyntax? {
  return elements.parent?.as(IfConfigClauseSyntax.self)?.parent?.parent?.as(IfConfigDeclSyntax.self)
}

/// The members of a type body in source order, with the members of every clause of each `#if` in
/// place of the `#if`. Whether a platform builds a member is left to `PlatformResolver`.
private func flattened(_ members: MemberBlockItemListSyntax) -> [MemberBlockItemSyntax] {
  return members.flatMap { member -> [MemberBlockItemSyntax] in
    guard let ifConfig = member.decl.as(IfConfigDeclSyntax.self) else {
      return [member]
    }
    return ifConfig.clauses.flatMap { clause -> [MemberBlockItemSyntax] in
      guard case .decls(let decls) = clause.elements else {
        return []
      }
      return flattened(decls)
    }
  }
}

/// A declared name qualified with the names of its enclosing types: `Options.Encoding`.
private func qualifiedName(_ name: String, in scope: [String]) -> String {
  (scope + [name]).joined(separator: ".")
}

// MARK: - Syntactic helpers (shared spelling with the macros)

extension TokenSyntax {
  /// The name a token spells, without the backticks Swift requires around a reserved word used as
  /// a name: `` `default` `` reads as `default`. Tokens that aren't identifiers, such as the `_`
  /// wildcard label, read as written.
  var identifierName: String {
    identifier?.name ?? text
  }
}

/// True when the modifiers make a member type-level (`static` or `class`).
// MARK: - `@Event` helpers

// The macro target can't be imported, so these are deliberate copies of `EventMacro`'s logic. They
// must stay in step with it: a drift changes the reported surface without failing any build.

/// The Swift name with a conventional `on` prefix stripped and the remainder decapitalized
/// (`onStatusChange` -> `statusChange`); names without the prefix pass through verbatim. A drift
/// from the macro's copy would produce listener names the module never emits.
func defaultEventName(for swiftName: String) -> String {
  guard swiftName.hasPrefix("on") else {
    return swiftName
  }
  let rest = swiftName.dropFirst(2)
  guard let first = rest.first, first.isUppercase else {
    return swiftName
  }
  return decapitalized(String(rest))
}

/// Lowercases the leading uppercase run the way Swift's API importer does: a single leading capital
/// is lowercased, and a longer acronym run keeps its last capital when a lowercase letter follows it
/// (`StatusChange` -> `statusChange`, `URLChange` -> `urlChange`, `URL` -> `url`).
private func decapitalized(_ name: String) -> String {
  let runEnd = name.firstIndex { !$0.isUppercase } ?? name.endIndex
  if name[..<runEnd].count > 1 && runEnd != name.endIndex {
    let lastCapital = name.index(before: runEnd)
    return name[..<lastCapital].lowercased() + name[lastCapital...]
  }
  return name[..<runEnd].lowercased() + name[runEnd...]
}

/// The function type underlying a property's type annotation, unwrapping attributes
/// (`@Sendable (P) -> Void`) and single-element parentheses (`((P) -> Void)`). `nil` when the
/// annotation is missing or isn't a function type.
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

/// The type without the specifiers written before it (`sending`, `consuming`), as `SpecifiedType` in the
/// macros gives it.
private func withoutSpecifiers(_ type: TypeSyntax) -> TypeSyntax {
  guard let attributed = type.as(AttributedTypeSyntax.self), !attributed.specifiers.isEmpty else {
    return type
  }
  return attributed.attributes.isEmpty ? attributed.baseType : TypeSyntax(attributed.with(\.specifiers, []))
}

/// True when a parameter takes the JavaScript runtime: its type, without specifiers such as `borrowing`,
/// is written as `JavaScriptRuntime` or `….JavaScriptRuntime`, or as an optional of it. This matches
/// `isRuntimeParameter` in the macros: a type that also carries attributes (`@Sendable`) isn't one.
private func takesRuntime(_ parameter: FunctionParameterSyntax) -> Bool {
  var type = parameter.type
  if let attributed = type.as(AttributedTypeSyntax.self) {
    guard attributed.attributes.isEmpty else {
      return false
    }
    type = attributed.baseType
  }
  if let wrapped = optionalWrappedType(of: type) {
    type = wrapped
  }
  if let identifier = type.as(IdentifierTypeSyntax.self) {
    return identifier.name.identifierName == "JavaScriptRuntime"
  }
  if let member = type.as(MemberTypeSyntax.self) {
    return member.name.identifierName == "JavaScriptRuntime"
  }
  return false
}

/// True when `node` is a function type or contains one anywhere inside it, mirroring
/// `firstFunctionType(in:)` in the macros.
private func containsFunctionType(_ node: some SyntaxProtocol) -> Bool {
  if node.is(FunctionTypeSyntax.self) {
    return true
  }
  return node.children(viewMode: .sourceAccurate).contains { containsFunctionType($0) }
}

/// True when an event's function type returns `Void`.
private func isVoidEventReturn(_ type: TypeSyntax) -> Bool {
  return isVoidType(type)
}

/// The function type a `@ViewProps` property declares, or `nil` when the type isn't a function.
/// Unwraps parentheses, attributes (`@Sendable`), and the optional spellings `T?`, `T!`,
/// `Optional<T>`, and `Swift.Optional<T>`, like `underlyingFunctionType` in `ViewPropsMacro`.
private func viewEventFunctionType(of type: TypeSyntax) -> FunctionTypeSyntax? {
  if let functionType = type.as(FunctionTypeSyntax.self) {
    return functionType
  }
  if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first {
    return viewEventFunctionType(of: only.type)
  }
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return viewEventFunctionType(of: attributed.baseType)
  }
  if let wrapped = optionalWrappedType(of: type) {
    return viewEventFunctionType(of: wrapped)
  }
  return nil
}

/// True when a `@ViewProps` event is written as an optional (`(() -> Void)?`, also after attributes),
/// which the macro rejects. Like the macros' `isOptionalType`, it reads only the outermost type.
private func isOptionalEventType(_ type: TypeSyntax) -> Bool {
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return isOptionalEventType(attributed.baseType)
  }
  return isOptionalType(type)
}

/// True if an `@Event` or `@JS` attribute lists the given option member (`@Event(.inline)`,
/// `@Event("name", EventOptions.inline)` or `@JS(.cached)`). Mirrors `hasOption` in the macros, which
/// also scans the elements of an array literal.
private func hasOption(_ attribute: AttributeSyntax, named option: String, optionType: String) -> Bool {
  guard let arguments = attribute.arguments?.as(LabeledExprListSyntax.self) else {
    return false
  }
  let namesOption = { (expression: ExprSyntax) in
    guard let member = expression.as(MemberAccessExprSyntax.self) else {
      return false
    }
    return member.declName.baseName.text == option && isOptionBase(member.base, optionType: optionType)
  }
  return arguments.contains { argument in
    guard argument.label == nil else {
      return false
    }
    if let array = argument.expression.as(ArrayExprSyntax.self) {
      return array.elements.contains { namesOption($0.expression) }
    }
    return namesOption(argument.expression)
  }
}

/// True when a member-access base is implicit (`.foo`), the option type itself (`JSOptions.foo`), or
/// module-qualified (`ExpoModulesCore.JSOptions.foo`). Mirrors `isOptionBase` in the macros.
private func isOptionBase(_ base: ExprSyntax?, optionType: String) -> Bool {
  guard let base else {
    return true
  }
  if let reference = base.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil {
    return reference.baseName.text == optionType
  }
  if let member = base.as(MemberAccessExprSyntax.self),
    let moduleRef = member.base?.as(DeclReferenceExprSyntax.self),
    moduleRef.argumentNames == nil,
    moduleRef.baseName.text == "ExpoModulesCore"
  {
    return member.declName.baseName.text == optionType
  }
  return false
}

/// The name in a `@JS` attribute's `.withAsync("name")` option, in the arguments or inside an array
/// literal (`@JS("load", [.withAsync("loadAsync")])`), or `nil` when the option is absent or its
/// argument isn't a string literal without interpolation. The name is the value of the literal.
/// Mirrors `asyncVariantOption` and `asyncVariantName` in the macros.
private func asyncVariantName(of attribute: AttributeSyntax) -> String? {
  guard let arguments = attribute.arguments?.as(LabeledExprListSyntax.self) else {
    return nil
  }
  let expressions = arguments.flatMap { argument -> [ExprSyntax] in
    guard argument.label == nil else {
      return []
    }
    if let array = argument.expression.as(ArrayExprSyntax.self) {
      return array.elements.map(\.expression)
    }
    return [argument.expression]
  }
  for expression in expressions {
    guard let call = expression.as(FunctionCallExprSyntax.self),
      let member = call.calledExpression.as(MemberAccessExprSyntax.self),
      member.declName.baseName.text == "withAsync",
      isOptionBase(member.base, optionType: "JSOptions")
    else {
      continue
    }
    guard call.arguments.count == 1,
      let argument = call.arguments.first,
      argument.label == nil
    else {
      return nil
    }
    return argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
  }
  return nil
}

/// The `SharedRef<T>` a class names as its superclass, or `nil` when it names another one or none.
/// Swift requires the superclass to come first in the inheritance clause, so only that entry is read.
private func sharedRefSuperclass(of node: some DeclGroupSyntax) -> ExportedSharedRef? {
  guard let superclass = node.inheritanceClause?.inheritedTypes.first?.type,
    case .sharedRef(let native) = typeNode(from: superclass)
  else {
    return nil
  }
  return ExportedSharedRef(
    native: native,
    nativeRefType: declaredNativeRefType(in: node.memberBlock.members) ?? "unknown"
  )
}

/// The superclass a class names, without generic arguments (`Outer.ImageRef`), or `nil` when it names
/// none, a base that ends the JavaScript class chain (`SharedObject`, `SharedRef`), or a protocol that a
/// class conforms to without a JavaScript superclass (`AnySharedObject`, `AnyJavaScriptClass`, and
/// `Sendable`, which a root class often names first, also as `@unchecked Sendable`). The first entry of
/// the inheritance clause is read, since Swift requires the superclass to come first. It may also be
/// another protocol, which then names no scanned class.
private func declaredSuperclass(of node: some DeclGroupSyntax) -> String? {
  guard let type = node.inheritanceClause?.inheritedTypes.first?.type else {
    return nil
  }
  if isViewStateType(type) {
    return nil
  }
  guard let spelling = spellingWithoutGenericArguments(of: type) else {
    return nil
  }
  let name = spelling.split(separator: ".").last.map(String.init) ?? spelling
  return chainBaseNames.contains(name) ? nil : spelling
}

/// The names that end the JavaScript class chain when a class names one of them first in its clause.
/// `ViewState<...>` is checked separately via `isViewStateType(_:)` so a non-generic `ViewState` isn't
/// treated as a shared object base.
private let chainBaseNames: Set<String> = [
  "SharedObject", "SharedRef", "AnySharedObject", "AnyJavaScriptClass", "Sendable",
]

/// True when `type` spells `ViewState<...>` or `ExpoModulesCore.ViewState<...>` with a generic
/// argument clause. Mirrors `inheritsFromViewState(_:)` in the macros.
private func isViewStateType(_ type: TypeSyntax) -> Bool {
  let unwrapped = unwrappedInheritedType(type)
  if let composition = unwrapped.as(CompositionTypeSyntax.self) {
    return composition.elements.contains { isViewStateType($0.type) }
  }
  if let identifier = unwrapped.as(IdentifierTypeSyntax.self) {
    return identifier.name.identifierName == "ViewState" && identifier.genericArgumentClause != nil
  }
  if let member = unwrapped.as(MemberTypeSyntax.self),
    member.baseType.as(IdentifierTypeSyntax.self)?.name.identifierName == "ExpoModulesCore"
  {
    return member.name.identifierName == "ViewState" && member.genericArgumentClause != nil
  }
  return false
}

/// True when the class's inheritance clause names `ViewState<...>` or `ExpoModulesCore.ViewState<...>`.
private func inheritsFromViewState(_ node: some DeclGroupSyntax) -> Bool {
  guard let inherited = node.inheritanceClause?.inheritedTypes else {
    return false
  }
  return inherited.contains { isViewStateType($0.type) }
}

/// A simple or qualified type name as written, without backticks or generic arguments, or `nil` for any
/// other kind of type. Unwraps leading attributes and single-element parentheses.
private func spellingWithoutGenericArguments(of type: TypeSyntax) -> String? {
  let unwrapped = unwrappedInheritedType(type)
  if let identifier = unwrapped.as(IdentifierTypeSyntax.self) {
    return identifier.name.identifierName
  }
  if let member = unwrapped.as(MemberTypeSyntax.self),
    let base = spellingWithoutGenericArguments(of: member.baseType)
  {
    return base + "." + member.name.identifierName
  }
  return nil
}

/// The value of the class's `nativeRefType` override when it returns a plain string literal: `"image"`
/// in `override var nativeRefType: String { "image" }`, also with `return` or inside a `get` block.
/// `.none` when the class declares no `nativeRefType` (core's default is `unknown`), and `.some(nil)`
/// when its getter is anything else.
private func declaredNativeRefType(in members: MemberBlockItemListSyntax) -> String?? {
  let binding = members.lazy
    .compactMap { $0.decl.as(VariableDeclSyntax.self) }
    .filter { !isTypeLevel($0.modifiers) }
    .flatMap { $0.bindings }
    .first { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "nativeRefType" }
  guard let binding else {
    return .none
  }
  let statements: CodeBlockItemListSyntax?
  switch binding.accessorBlock?.accessors {
  case .getter(let body):
    statements = body
  case .accessors(let accessors):
    statements = accessors.first { $0.accessorSpecifier.tokenKind == .keyword(.get) }?.body?.statements
  case nil:
    statements = nil
  }
  guard let statements, statements.count == 1, let item = statements.first?.item else {
    return .some(nil)
  }
  let expression = item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self)
  guard let literal = expression?.as(StringLiteralExprSyntax.self),
    let value = literal.representedLiteralValue
  else {
    return .some(nil)
  }
  return .some(value)
}

/// Whether a global actor attribute other than `@JavaScriptActor` isolates the declaration, as the macros read it:
/// an attribute whose name ends in `Actor`. A property of a view with one isn't bound.
private func hasNonJavaScriptActorGlobalActor(_ attributes: AttributeListSyntax) -> Bool {
  return attributes.contains { element in
    guard let name = element.as(AttributeSyntax.self)?.attributeName.trimmedDescription, name.hasSuffix("Actor") else {
      return false
    }
    return name != "JavaScriptActor" && !name.hasSuffix(".JavaScriptActor")
  }
}

/// True when `element` is `@MainActor` (or `@Swift.MainActor`).
private func isMainActorAttribute(_ element: AttributeListSyntax.Element) -> Bool {
  guard let name = element.as(AttributeSyntax.self)?.attributeName.trimmedDescription else {
    return false
  }
  return name == "MainActor" || name == "Swift.MainActor"
}

/// True when a `@SharedObject` class carries an explicit `@MainActor` attribute.
/// Mirrors `isMainActorSharedObjectClass(_:)` in the macros.
private func isMainActorSharedObjectClass(_ node: some DeclGroupSyntax) -> Bool {
  return node.attributes.contains(where: isMainActorAttribute)
}

/// True when a `@JS` function's body is only `#script(...)`, so it runs directly in JavaScript rather
/// than on `@MainActor`.
private func isScriptFunction(_ funcDecl: FunctionDeclSyntax) -> Bool {
  guard let statements = funcDecl.body?.statements, statements.count == 1, let item = statements.first else {
    return false
  }
  var node = Syntax(item.item)
  if let statement = node.as(ExpressionStmtSyntax.self) {
    node = Syntax(statement.expression)
  }
  return node.asProtocol(FreestandingMacroExpansionSyntax.self)?.macroName.text == "script"
}

/// True when a `@JS` function on a `@SharedObject` runs on `@MainActor` and therefore returns a promise.
/// Mirrors `isMainActorSharedObjectFunction(_:in:)` in the macros.
private func isMainActorSharedObjectFunction(
  _ funcDecl: FunctionDeclSyntax,
  attribute: AttributeSyntax,
  isMainActorClass: Bool
) -> Bool {
  if isScriptFunction(funcDecl)
    || hasOption(attribute, named: "concurrent", optionType: "JSOptions")
    || funcDecl.attributes.contains(where: {
      guard let name = $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription else {
        return false
      }
      return name == "concurrent" || name == "Swift.concurrent"
    })
  {
    return false
  }
  if funcDecl.attributes.contains(where: isMainActorAttribute) {
    return true
  }
  if runsOnJavaScriptThread(funcDecl)
    || funcDecl.attributes.contains(where: {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.hasSuffix("Actor") == true
    })
  {
    return false
  }
  return isMainActorClass
}

/// True when a `@JS` initializer on a `@SharedObject` is isolated to `@MainActor`.
/// Mirrors `isMainActorSharedObjectInitializer(_:in:)` in the macros.
private func isMainActorSharedObjectInitializer(
  _ initDecl: InitializerDeclSyntax,
  isMainActorClass: Bool
) -> Bool {
  if initDecl.attributes.contains(where: isMainActorAttribute) {
    return true
  }
  if initDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.nonisolated) })
    || initDecl.attributes.contains(where: {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.hasSuffix("Actor") == true
    })
  {
    return false
  }
  return isMainActorClass
}

/// True when the binding calls a `@JS` function of a view from the JavaScript thread instead of the main actor: it's
/// `nonisolated`, or it's isolated to `@JavaScriptActor`. Mirrors `runsOnJavaScriptThread(_:)` in the macros.
private func runsOnJavaScriptThread(_ funcDecl: FunctionDeclSyntax) -> Bool {
  if funcDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.nonisolated) }) {
    return true
  }
  return funcDecl.attributes.contains { element in
    guard let name = element.as(AttributeSyntax.self)?.attributeName.trimmedDescription else {
      return false
    }
    return name == "JavaScriptActor" || name.hasSuffix(".JavaScriptActor")
  }
}

/// True when `@JS` reports the stored `var` of a view, so the macro doesn't bind it. Mirrors
/// `storedViewPropertyProblem(of:)` in the macros. It applies to a stored `var` that isn't `lazy` and has no global
/// actor: one that isn't `nonisolated`, or a `nonisolated` one that the mutex of `@_MutexStored` can't keep,
/// since it declares more than one property, is `weak` or `unowned`, has `willSet` or `didSet`, or has neither a type
/// annotation nor a literal initial value.
private func isUnboundStoredViewProperty(_ varDecl: VariableDeclSyntax) -> Bool {
  guard varDecl.bindingSpecifier.tokenKind == .keyword(.var),
    varDecl.bindings.allSatisfy(isStoredBinding),
    !varDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.lazy) }),
    !varDecl.attributes.contains(where: {
      $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.hasSuffix("Actor") == true
    })
  else {
    return false
  }
  guard let nonisolated = varDecl.modifiers.first(where: { $0.name.tokenKind == .keyword(.nonisolated) }) else {
    return true
  }
  guard nonisolated.detail == nil else {
    return false
  }
  guard varDecl.bindings.count == 1,
    let binding = varDecl.bindings.first,
    binding.pattern.is(IdentifierPatternSyntax.self)
  else {
    return true
  }
  if varDecl.modifiers.contains(where: {
    $0.name.tokenKind == .keyword(.weak) || $0.name.tokenKind == .keyword(.unowned)
  }) {
    return true
  }
  return binding.accessorBlock != nil
    || (binding.typeAnnotation == nil && binding.initializer.flatMap { inferredLiteralType(of: $0.value) } == nil)
}

private func isTypeLevel(_ modifiers: DeclModifierListSyntax) -> Bool {
  modifiers.contains {
    $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
  }
}

/// True when a modifier excludes a property from being a `@Record` field or a `@ViewProps` prop
/// (`static`, `class`, `private`, `fileprivate`, `lazy`), mirroring `isExcludedByModifier` in the
/// macros.
private func isExcludedByModifier(
  _ modifiers: DeclModifierListSyntax,
  excludePrivateSet: Bool = true
) -> Bool {
  modifiers.contains { modifier in
    switch modifier.name.tokenKind {
    case .keyword(.static), .keyword(.class), .keyword(.lazy):
      return true
    case .keyword(.private), .keyword(.fileprivate):
      return excludePrivateSet || modifier.detail == nil
    default:
      return false
    }
  }
}

/// The protocol whose conformance marks an enum as convertible at the JS boundary. Core converts such
/// an enum through `Coding/…+Enumerable`, keyed on this conformance, so the scanner keys on it too.
let enumerableConformanceName = "Enumerable"

/// Unwraps leading attributes/specifiers (`nonisolated`, `@preconcurrency`, `@unchecked`) and
/// single-element unlabeled parentheses around `type`.
private func unwrappedInheritedType(_ type: TypeSyntax) -> TypeSyntax {
  var current = type
  while true {
    if let attributed = current.as(AttributedTypeSyntax.self) {
      current = attributed.baseType
    } else if let tuple = current.as(TupleTypeSyntax.self),
      tuple.elements.count == 1,
      let element = tuple.elements.first,
      element.firstName == nil || element.firstName?.tokenKind == .wildcard
    {
      current = element.type
    } else {
      return current
    }
  }
}

/// The trailing identifier name of a simple or qualified type (`ExpoModulesCore.Enumerable` ->
/// `Enumerable`), without backticks, or `nil` for other type kinds (such as a composition).
private func trailingTypeName(of type: TypeSyntax) -> String? {
  let base = unwrappedInheritedType(type)
  if let identifier = base.as(IdentifierTypeSyntax.self) {
    return identifier.name.identifierName
  }
  if let member = base.as(MemberTypeSyntax.self) {
    return member.name.identifierName
  }
  return nil
}

/// True when `type` names `name`, looking through attributes, parentheses, and `&` compositions.
private func inheritedType(_ type: TypeSyntax, matches name: String) -> Bool {
  let base = unwrappedInheritedType(type)
  if let composition = base.as(CompositionTypeSyntax.self) {
    return composition.elements.contains { inheritedType($0.type, matches: name) }
  }
  return trailingTypeName(of: base) == name
}

/// True when an inheritance clause names `name`. Matched on the trailing component of the written
/// spelling, so a qualified `ExpoModulesCore.Enumerable` counts, looking through attributes
/// (`nonisolated`, `@preconcurrency`), parentheses, and `&` compositions. Purely syntactic: a
/// conformance added in a separate `extension`, or inherited through another protocol, is invisible
/// to a scan and so is not reported.
func inherits(from name: String, in clause: InheritanceClauseSyntax?) -> Bool {
  guard let clause else {
    return false
  }
  return clause.inheritedTypes.contains { inheritedType($0.type, matches: name) }
}

/// The raw value a case writes, or `nil` when it writes none.
///
/// A string literal is reported **decoded**: `case a = "act"` yields `act`, with no quotes, because a
/// `String` raw value is always fully known (see `derivedStringRawValue(for:rawType:)`) and a consumer
/// should not have to unquote it. Every other expression is reported as **source text**, since an
/// integer raw value may be any literal expression the scanner can't evaluate. Which of the two a
/// `rawValue` holds follows from the enum's `rawType`, and `ExportedEnumCase` documents that contract.
///
/// A literal this can't decode (such as an interpolated string `"x\(y)"`, not a legal raw value
/// anyway) is treated as writing no raw value rather than reported half-read. A `String` case then
/// falls back to the derived name, keeping that invariant intact.
private func writtenRawValue(of element: EnumCaseElementSyntax) -> String? {
  guard let value = element.rawValue?.value else {
    return nil
  }
  guard let literal = value.as(StringLiteralExprSyntax.self) else {
    // Not a string: an integer literal, a negative value, or an expression. Source text verbatim.
    return value.trimmedDescription
  }
  return literal.representedLiteralValue
}

/// The raw value Swift gives a `String`-backed case that writes none: the case's own name.
///
/// Only `String` is derived. Its defaulting is per-case and carry-free, so a case that can't be read
/// can't affect any other, and every legal spelling is a single-segment literal. That closes the case
/// and lets a `String`-backed enum report a raw value on *every* case. `Int` continues
/// from the preceding case's value (`case a = 1; case b` makes `b` 2), whether that value was written
/// or itself derived, so one unreadable expression would corrupt every case after it. Deriving it
/// partially would be worse than not deriving it, so integer-backed enums report only what's written
/// and the consumer applies the continuation rule.
private func derivedStringRawValue(for caseName: String, rawType: TypeNode?) -> String? {
  // `String` is a `.primitive`, but a qualified `Swift.String` parses as a `.ref`, and both are legal
  // raw types. Matching the trailing component covers each, the same way the conformance check does.
  let name: String?
  switch rawType {
  case .primitive(let spelling, _), .ref(let spelling, _, _):
    name = spelling.split(separator: ".").last.map(String.init)
  default:
    name = nil
  }
  guard name == "String" else {
    return nil
  }
  // Decoded, matching how a written string literal is reported: the value, not its source spelling.
  return caseName
}

/// Protocols an `Enumerable` enum commonly adopts, which a syntactic scan would otherwise mistake for
/// a raw value type when one is written ahead of the conformance (`enum E: Codable, Enumerable`, which
/// has no raw type). Only the first inherited entry is ever tested against this, so the list needs to
/// name just what can legally precede `Enumerable`, not every protocol in existence.
private let knownNonRawValueProtocols: Set<String> = [
  "CaseIterable", "Codable", "Decodable", "Encodable", "Equatable", "Error", "Hashable",
  "Identifiable", "Sendable", enumerableConformanceName,
]

/// The raw value type of an enum, or `nil` when it declares none.
///
/// Swift allows a raw type only in first position, so nothing after the first entry can be one. The
/// first entry is still not necessarily a raw type: `enum E: Codable, Enumerable` is a legal
/// raw-value-less enum, and a scan can't resolve a bare name to tell a protocol from a type. It's
/// matched against `knownNonRawValueProtocols` instead, which covers what an `Enumerable` enum
/// realistically adopts. An unlisted protocol written first would still be misreported as a raw type;
/// that is the residual limit of reading this syntactically.
func rawValueType(of clause: InheritanceClauseSyntax?) -> TypeNode? {
  guard let first = clause?.inheritedTypes.first?.type,
    let trailing = trailingTypeName(of: first),
    !knownNonRawValueProtocols.contains(trailing)
  else {
    return nil
  }
  return typeNode(from: first)
}

/// The type wrapped by one optional layer (`T?`, `T!`, `Optional<T>`, or `Swift.Optional<T>`), or
/// `nil` when the type isn't optional.
private func optionalWrappedType(of type: TypeSyntax) -> TypeSyntax? {
  if let optional = type.as(OptionalTypeSyntax.self) {
    return optional.wrappedType
  }
  if let implicitlyUnwrapped = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
    return implicitlyUnwrapped.wrappedType
  }
  let clause: GenericArgumentClauseSyntax?
  if let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.identifierName == "Optional" {
    clause = identifier.genericArgumentClause
  } else if let member = type.as(MemberTypeSyntax.self),
    member.name.identifierName == "Optional",
    member.baseType.as(IdentifierTypeSyntax.self)?.name.identifierName == "Swift"
  {
    clause = member.genericArgumentClause
  } else {
    clause = nil
  }
  if let arguments = clause?.arguments, arguments.count == 1,
    let argument = arguments.first,
    case .type(let wrapped) = argument.argument
  {
    return wrapped
  }
  return nil
}

/// True when a type is written as an optional: `T?`, `T!`, `Optional<T>`, or `Swift.Optional<T>`,
/// also in parentheses (`(T?)`) or behind attributes, mirroring the macros' `isOptionalType`.
private func isOptionalType(_ type: TypeSyntax) -> Bool {
  if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
    only.firstName == nil || only.firstName?.tokenKind == .wildcard
  {
    return isOptionalType(only.type)
  }
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return isOptionalType(attributed.baseType)
  }
  return optionalWrappedType(of: type) != nil
}

/// The first attribute whose name matches `name` as `attributeName(of:)` reads it, so
/// `@ExpoView<CardProps>` and `@ExpoModulesCore.ExpoView<CardProps>` match `ExpoView`. A local copy of
/// the macros' helper (the macro target can't be imported here).
extension AttributeListSyntax {
  fileprivate func firstAttribute(named name: String) -> AttributeSyntax? {
    for element in self {
      if let attribute = element.as(AttributeSyntax.self),
        attributeName(of: attribute) == name
      {
        return attribute
      }
    }
    return nil
  }
}

/// The type names in an attribute's `label: [A.self, B.self]` argument, in source order. A qualified
/// `Outer.A.self` keeps its full spelling. Returns an empty array when the argument is absent or isn't
/// an array literal. A local copy of the macros' helper (the macro target can't be imported here).
private func classListArgument(of attribute: AttributeSyntax, label: String) -> [String] {
  guard let args = attribute.arguments?.as(LabeledExprListSyntax.self),
    let array = args.first(where: { $0.label?.text == label })?.expression.as(ArrayExprSyntax.self)
  else {
    return []
  }
  return array.elements.compactMap { element in
    guard let memberAccess = element.expression.as(MemberAccessExprSyntax.self),
      memberAccess.declName.baseName.text == "self",
      let base = memberAccess.base,
      base.is(DeclReferenceExprSyntax.self) || base.is(MemberAccessExprSyntax.self)
        || base.is(GenericSpecializationExprSyntax.self)
    else {
      return nil
    }
    return String(base.trimmedDescription.filter { $0 != "`" })
  }
}

/// The props type of `@ViewProps(extending: BaseProps.self)` without backticks (`BaseProps`,
/// `Outer.BaseProps`), or `nil` without an `extending:` argument of that shape, which the macro rejects.
private func extendedPropsType(of attribute: AttributeSyntax) -> String? {
  guard let arguments = attribute.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
    let argument = arguments.first, argument.label?.text == "extending",
    let memberAccess = argument.expression.as(MemberAccessExprSyntax.self),
    memberAccess.declName.baseName.text == "self",
    let base = memberAccess.base,
    base.is(DeclReferenceExprSyntax.self) || base.is(MemberAccessExprSyntax.self)
  else {
    return nil
  }
  return String(base.trimmedDescription.filter { $0 != "`" })
}

/// The type annotation of `binding`, or the trailing type annotation shared across comma-separated
/// uninitialized bindings in `varDecl` (`var a, b: Int`). Stops at any binding that carries an
/// initializer, since Swift doesn't propagate a later type annotation across an initialized binding
/// (`var a = 1, b: String`). Mirrors `resolvedTypeAnnotation(of:in:)` in the macros.
private func resolvedTypeAnnotation(of binding: PatternBindingSyntax, in varDecl: VariableDeclSyntax) -> TypeSyntax? {
  if let annotation = binding.typeAnnotation?.type {
    return annotation
  }
  guard binding.initializer == nil else {
    return nil
  }
  var seen = false
  for candidate in varDecl.bindings {
    if !seen {
      if candidate.id == binding.id {
        seen = true
      }
      continue
    }
    if let annotation = candidate.typeAnnotation?.type {
      return annotation
    }
    if candidate.initializer != nil {
      return nil
    }
  }
  return nil
}

/// The node for a property/field value type: the annotation, else the literal default's inferred
/// primitive (`var n = 1` -> `Int`), else `nil`.
private func valueTypeNode(annotation: TypeSyntax?, initializer: ExprSyntax?) -> TypeNode? {
  if let annotation {
    return typeNode(from: annotation)
  }
  return initializer.flatMap(inferredLiteralType)
}

/// The node for a simple literal default (`var n = 1` -> `Int`, `var n = -1` -> `Int`); `nil` for
/// anything non-literal.
private func inferredLiteralType(of expression: ExprSyntax) -> TypeNode? {
  if let prefix = expression.as(PrefixOperatorExprSyntax.self),
    prefix.operator.text == "-" || prefix.operator.text == "+"
  {
    if prefix.expression.is(IntegerLiteralExprSyntax.self) {
      return .primitive(name: "Int", jsType: .number)
    }
    if prefix.expression.is(FloatLiteralExprSyntax.self) {
      return .primitive(name: "Double", jsType: .number)
    }
    return nil
  }
  switch expression.kind {
  case .stringLiteralExpr:
    return .primitive(name: "String", jsType: .string)
  case .integerLiteralExpr:
    return .primitive(name: "Int", jsType: .number)
  case .floatLiteralExpr:
    return .primitive(name: "Double", jsType: .number)
  case .booleanLiteralExpr:
    return .primitive(name: "Bool", jsType: .boolean)
  default:
    return nil
  }
}

/// True when a `var` or `let` binding is a stored property: it has no accessor block, or only
/// `willSet` / `didSet` property observers. Mirrors `isStoredBinding` in the macros.
private func isStoredBinding(_ binding: PatternBindingSyntax) -> Bool {
  guard case .accessors(let accessors) = binding.accessorBlock?.accessors else {
    return binding.accessorBlock == nil
  }
  return !accessors.isEmpty
    && accessors.allSatisfy {
      $0.accessorSpecifier.tokenKind == .keyword(.willSet) || $0.accessorSpecifier.tokenKind == .keyword(.didSet)
    }
}
