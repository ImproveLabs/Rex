import SwiftParser
import SwiftSyntax

/// Reads the first string-literal argument of an attribute, e.g. `@JS("doWork")` -> "doWork".
/// Returns nil if the attribute has no arguments or the first argument is not an unlabeled string
/// literal without interpolation, such as the `symbol:` argument of `@JS(symbol: "app.id")`. The
/// name is in the form of `literalContent(of:)`.
internal func jsNameArgument(of attribute: AttributeSyntax) -> String? {
  guard let args = attribute.arguments?.as(LabeledExprListSyntax.self),
    let first = args.first,
    first.label == nil,
    let literal = first.expression.as(StringLiteralExprSyntax.self)
  else {
    return nil
  }
  return literalContent(of: literal)
}

/// The value of a string literal as the content of a plain Swift string literal: the value with its
/// escape sequences decoded, and escaped again by `swiftStringLiteral(_:)` without the quotes. So
/// the generated code can put it between quotes whatever the literal is: a raw string (`#"a"b"#`)
/// reads as `a\"b`, and literals with the same value (`"id"`, `"\u{69}d"`) read the same. `nil` for
/// a literal with interpolation.
internal func literalContent(of literal: StringLiteralExprSyntax) -> String? {
  guard let value = literal.representedLiteralValue else {
    return nil
  }
  return swiftStringLiteralContent(value)
}

/// The value of a string in the form of `literalContent(of:)`, which escapes it for a plain Swift string
/// literal.
internal func stringValue(ofLiteralContent content: String) -> String {
  var parser = Parser("\"\(content)\"")
  return ExprSyntax.parse(from: &parser).as(StringLiteralExprSyntax.self)?.representedLiteralValue ?? content
}

/// `value` escaped so it can be placed directly between quotes in a plain Swift string literal.
internal func swiftStringLiteralContent(_ value: String) -> String {
  return String(swiftStringLiteral(value).dropFirst().dropLast())
}

/// A Swift string literal whose value is `value`. A quote, a backslash and the control characters are
/// escaped, so any value gives a valid literal.
internal func swiftStringLiteral(_ value: String) -> String {
  var literal = "\""
  for scalar in value.unicodeScalars {
    switch scalar {
    case "\"":
      literal += "\\\""
    case "\\":
      literal += "\\\\"
    case "\n":
      literal += "\\n"
    case "\r":
      literal += "\\r"
    case "\t":
      literal += "\\t"
    case _ where scalar.value < 0x20 || scalar.value == 0x7F:
      literal += "\\u{\(String(scalar.value, radix: 16))}"
    default:
      literal.unicodeScalars.append(scalar)
    }
  }
  return literal + "\""
}

/// True if the attribute lists the given option member, e.g. `@JS(.concurrent)`, `@Event(.inline)` or
/// `@Event("name", EventOptions.inline)` -> true for the matching name. Options are written as
/// member-access expressions, one per variadic argument. Array literals are scanned too, though the
/// variadic declarations in `expo-modules-core` don't accept them. The leading string literal, when
/// present, is the JS name and is skipped, and so is the `symbol:` argument of `@JS`.
internal func hasOption(_ attribute: AttributeSyntax, named option: String, optionType: String) -> Bool {
  guard let args = attribute.arguments?.as(LabeledExprListSyntax.self) else {
    return false
  }
  for arg in args where arg.label == nil {
    if namesOption(arg.expression, option, optionType: optionType) {
      return true
    }
    if let array = arg.expression.as(ArrayExprSyntax.self),
      array.elements.contains(where: { namesOption($0.expression, option, optionType: optionType) })
    {
      return true
    }
  }
  return false
}

/// True when `base` is absent (implicit member syntax `.foo`) or names `<optionType>` (optionally
/// qualified with `ExpoModulesCore.`).
internal func isOptionBase(_ base: ExprSyntax?, optionType: String) -> Bool {
  guard let base else {
    return true
  }
  let text = base.trimmedDescription
  return text == optionType || text == "\(macrosModuleName).\(optionType)"
}

/// True when the expression is the member access `.<option>` (or `<optionType>.<option>`,
/// `ExpoModulesCore.<optionType>.<option>`).
internal func namesOption(_ expression: ExprSyntax, _ option: String, optionType: String) -> Bool {
  guard let member = expression.as(MemberAccessExprSyntax.self),
    isOptionBase(member.base, optionType: optionType)
  else {
    return false
  }
  return member.declName.baseName.text == option
}

/// True if the `@JS`-marked declaration opted into running off the JavaScript thread with
/// `@JS(.concurrent)`. Such a member is left unstamped and gets `@concurrent` instead, so its body
/// runs on the concurrent pool rather than inheriting the JS thread.
internal func isConcurrentJSMember(_ decl: DeclSyntaxProtocol) -> Bool {
  guard let attribute = memberAttributes(of: decl).firstAttribute(named: "JS") else {
    return false
  }
  return hasOption(attribute, named: "concurrent", optionType: "JSOptions")
}

/// True if a `@JS` attribute lists `.cached`. The getter of such a property stores its first value as a
/// data property on the JavaScript object, like the getter of a `lazy var` (see `JSProperty`). `@JS`
/// reports the option on anything other than a getter-only computed property.
internal func hasCachedOption(_ attribute: AttributeSyntax) -> Bool {
  return hasOption(attribute, named: "cached", optionType: "JSOptions")
}

/// The `.withAsync("name")` option of a `@JS` attribute, e.g. `@JS(.withAsync("loadAsync"))` or
/// `@JS("load", [.withAsync("loadAsync")])`, or `nil` when the attribute doesn't list it. When the
/// option is listed more than once, the first one counts and `@JS` reports the others.
internal func asyncVariantOption(of attribute: AttributeSyntax) -> FunctionCallExprSyntax? {
  return asyncVariantOptions(of: attribute).first
}

/// Every `.withAsync(...)` option of a `@JS` attribute, in source order. Like `hasOption`, it scans
/// the unlabeled arguments and the elements of an array literal.
internal func asyncVariantOptions(of attribute: AttributeSyntax) -> [FunctionCallExprSyntax] {
  guard let args = attribute.arguments?.as(LabeledExprListSyntax.self) else {
    return []
  }
  var result: [FunctionCallExprSyntax] = []
  for arg in args where arg.label == nil {
    if let array = arg.expression.as(ArrayExprSyntax.self) {
      result.append(contentsOf: array.elements.compactMap { asyncOptionCall($0.expression) })
    } else if let call = asyncOptionCall(arg.expression) {
      result.append(call)
    }
  }
  return result
}

/// The expression as a `.withAsync(...)` call (or `JSOptions.withAsync(...)`), or `nil` for anything
/// else.
private func asyncOptionCall(_ expression: ExprSyntax) -> FunctionCallExprSyntax? {
  guard let call = expression.as(FunctionCallExprSyntax.self),
    let member = call.calledExpression.as(MemberAccessExprSyntax.self),
    isOptionBase(member.base, optionType: "JSOptions"),
    member.declName.baseName.text == "withAsync"
  else {
    return nil
  }
  return call
}

/// The JavaScript name a `.withAsync("name")` option gives the promise-returning variant, with the
/// token of its string literal, where a name collision is reported. `nil` when the argument isn't a
/// string literal without interpolation, which `@JS` reports. The name is in the form of
/// `literalContent(of:)`.
internal func asyncVariantName(of option: FunctionCallExprSyntax) -> (name: String, token: TokenSyntax)? {
  guard option.arguments.count == 1,
    let argument = option.arguments.first,
    argument.label == nil,
    let literal = argument.expression.as(StringLiteralExprSyntax.self),
    let name = literalContent(of: literal)
  else {
    return nil
  }
  return (name, literal.segments.first?.as(StringSegmentSyntax.self)?.content ?? literal.openingQuote)
}

/// True if the `@JS`-marked declaration lists `.withAsync("name")`. Such a function is left
/// unstamped, because its promise-returning variant calls it on the concurrent pool.
internal func hasAsyncVariant(_ decl: DeclSyntaxProtocol) -> Bool {
  guard let attribute = memberAttributes(of: decl).firstAttribute(named: "JS") else {
    return false
  }
  return asyncVariantOption(of: attribute) != nil
}

/// True if Swift gives a `var` of this type an implicit `nil` initial value, so `init() {}` can leave
/// it uninitialized. Only the `T?` and `T!` sugar gets an implicit `nil`, also in parentheses (`(T?)`):
/// a property written as `Optional<T>` has no default.
internal func hasImplicitNilDefault(_ type: TypeSyntax) -> Bool {
  let type = withoutParentheses(type)
  return type.is(OptionalTypeSyntax.self) || type.is(ImplicitlyUnwrappedOptionalTypeSyntax.self)
}

/// True when a `var` or `let` binding is a stored property: it has no accessor block, or only
/// `willSet` / `didSet` property observers.
internal func isStoredBinding(_ binding: PatternBindingSyntax) -> Bool {
  guard case .accessors(let accessors) = binding.accessorBlock?.accessors else {
    return binding.accessorBlock == nil
  }
  return !accessors.isEmpty
    && accessors.allSatisfy {
      $0.accessorSpecifier.tokenKind == .keyword(.willSet) || $0.accessorSpecifier.tokenKind == .keyword(.didSet)
    }
}

/// The binding's own type annotation, or the trailing annotation shared with preceding uninitialized
/// bindings (e.g. `var a, b: String`). A binding with an initializer stops the walk so `var a = 1,
/// b: String` doesn't attribute `String` to `a`.
internal func resolvedTypeAnnotation(
  of binding: PatternBindingSyntax,
  in varDecl: VariableDeclSyntax
) -> TypeAnnotationSyntax? {
  if let typeAnnotation = binding.typeAnnotation {
    return typeAnnotation
  }
  guard binding.initializer == nil else {
    return nil
  }
  var foundBinding = false
  for candidate in varDecl.bindings {
    if foundBinding {
      if let typeAnnotation = candidate.typeAnnotation {
        return typeAnnotation
      }
      if candidate.initializer != nil {
        return nil
      }
    }
    if candidate.id == binding.id {
      foundBinding = true
    }
  }
  return nil
}

/// True if the type is written as an optional: `T?`, `T!`, `Optional<T>`, or `Swift.Optional<T>`,
/// also in parentheses (`(T?)`), which Swift treats as the same type. Used to decide argument
/// requiredness (an optional parameter may be omitted) and record-field nullability.
internal func isOptionalType(_ type: TypeSyntax) -> Bool {
  let type = withoutParentheses(type)
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return isOptionalType(attributed.baseType)
  }
  return optionalWrappedType(type) != nil
}

/// True when the parameter takes the JavaScript runtime instead of a JavaScript argument: its type,
/// without specifiers, is written as `JavaScriptRuntime` (or `….JavaScriptRuntime`), or as an optional
/// of it. The binding passes the runtime of the call, and JavaScript doesn't see the parameter. `@JS`
/// requires it to be the last parameter, labeled `in` or `runtime`, `borrowing` and not optional (see
/// `diagnoseRuntimeParameter`). A macro can't resolve types, so a typealias or a subclass of
/// `JavaScriptRuntime` isn't detected.
internal func isRuntimeParameter(_ parameter: FunctionParameterSyntax) -> Bool {
  let type = SpecifiedType(parameter.type).type
  return baseIdentifier(of: optionalWrappedType(type) ?? type) == "JavaScriptRuntime"
}

/// A parameter's type split from the specifiers written in front of it (`borrowing`, `consuming`,
/// `sending`, `inout`, `isolated`, ...). The specifiers aren't part of the type: the decode call and
/// the conformance assertion need the bare type (`borrowing Point.decode(...)` isn't valid Swift), and
/// a decoded argument is a fresh owned value, so it can be passed under any ownership convention.
internal struct SpecifiedType {
  /// The type without its specifiers.
  let type: TypeSyntax
  /// The specifiers written before the type, in source order.
  let specifiers: [String]

  init(_ type: TypeSyntax) {
    if let attributed = type.as(AttributedTypeSyntax.self), !attributed.specifiers.isEmpty {
      self.specifiers = attributed.specifiers.map(\.trimmedDescription)
      self.type =
        attributed.attributes.isEmpty
        ? attributed.baseType : TypeSyntax(attributed.with(\.specifiers, []))
    } else {
      self.specifiers = []
      self.type = type
    }
  }

  /// The first specifier a decoded argument can't honor: `inout` (JavaScript can't observe a write
  /// back) or `isolated` (the argument doesn't carry an isolation).
  var unsupportedSpecifier: String? {
    return specifiers.first { !ownershipSpecifiers.contains($0) }
  }
}

/// The ownership specifiers a parameter may carry. They only change how the argument is passed, which
/// a fresh decoded value satisfies either way.
internal let ownershipSpecifiers: Set<String> = ["borrowing", "consuming", "sending", "__shared", "__owned"]

/// The type inside any number of unlabeled one-element parentheses: `(T)`, `((T))`, and `(_: T)`
/// are `T`. A label would make it a tuple, which Swift rejects with a single element anyway.
internal func withoutParentheses(_ type: TypeSyntax) -> TypeSyntax {
  guard let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
    only.firstName == nil || only.firstName?.tokenKind == .wildcard
  else {
    return type
  }
  return withoutParentheses(only.type)
}

/// The type wrapped by one optional layer (`T?`, `T!`, `Optional<T>`, or `Swift.Optional<T>`), or
/// `nil` when the type isn't optional.
internal func optionalWrappedType(_ type: TypeSyntax) -> TypeSyntax? {
  if let optional = type.as(OptionalTypeSyntax.self) {
    return optional.wrappedType
  }
  if let implicitlyUnwrapped = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
    return implicitlyUnwrapped.wrappedType
  }
  if let arguments = genericArguments(of: type, named: "Optional"), arguments.count == 1 {
    return arguments[0]
  }
  return nil
}

/// The element type of `[T]` or `Array<T>`, or `nil` for any other type.
internal func arrayElementType(_ type: TypeSyntax) -> TypeSyntax? {
  if let array = type.as(ArrayTypeSyntax.self) {
    return array.element
  }
  guard let arguments = genericArguments(of: type, named: "Array"), arguments.count == 1 else {
    return nil
  }
  return arguments[0]
}

/// The key and value types of `[K: V]`, `Dictionary<K, V>`, or `Swift.Dictionary<K, V>`, or `nil`
/// for any other type.
internal func dictionaryKeyValueTypes(_ type: TypeSyntax) -> (key: TypeSyntax, value: TypeSyntax)? {
  if let dictionary = type.as(DictionaryTypeSyntax.self) {
    return (dictionary.key, dictionary.value)
  }
  guard let arguments = genericArguments(of: type, named: "Dictionary"), arguments.count == 2 else {
    return nil
  }
  return (arguments[0], arguments[1])
}

/// The value type of `[String: V]` or `Dictionary<String, V>`, or `nil` for any other type, including a
/// dictionary with a different key type.
internal func stringKeyedDictionaryValueType(_ type: TypeSyntax) -> TypeSyntax? {
  guard let (key, value) = dictionaryKeyValueTypes(type) else {
    return nil
  }
  return isStringType(key) ? value : nil
}

/// The element type of `Set<T>`, or `nil` for any other type.
internal func setElementType(_ type: TypeSyntax) -> TypeSyntax? {
  guard let arguments = genericArguments(of: type, named: "Set"), arguments.count == 1 else {
    return nil
  }
  return arguments[0]
}

/// The type arguments of a generic type spelled `<name><…>` (or `Swift.<name><…>`), or `nil` when the
/// type has another name or no type arguments.
private func genericArguments(of type: TypeSyntax, named name: String) -> [TypeSyntax]? {
  let clause: GenericArgumentClauseSyntax?
  if let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.text == name {
    clause = identifier.genericArgumentClause
  } else if let member = type.as(MemberTypeSyntax.self),
    member.name.text == name,
    member.baseType.as(IdentifierTypeSyntax.self)?.name.text == "Swift"
  {
    clause = member.genericArgumentClause
  } else {
    return nil
  }
  guard let clause else {
    return nil
  }
  var types: [TypeSyntax] = []
  for argument in clause.arguments {
    guard case .type(let type) = argument.argument else {
      return nil
    }
    types.append(type)
  }
  return types
}

/// True when the type is `String` or `Swift.String`.
private func isStringType(_ type: TypeSyntax) -> Bool {
  if let identifier = type.as(IdentifierTypeSyntax.self) {
    return identifier.name.text == "String" && identifier.genericArgumentClause == nil
  }
  if let member = type.as(MemberTypeSyntax.self), member.name.text == "String" {
    return member.baseType.as(IdentifierTypeSyntax.self)?.name.text == "Swift"
  }
  return false
}

/// True when the modifiers make the member type-level (`static` or `class`). A shared object routes
/// such members to its constructor (JS-static) and instance members to its prototype; the `@JS`
/// conformance assertion also uses this to emit its peer in the matching metatype context.
internal func isTypeLevel(_ modifiers: DeclModifierListSyntax) -> Bool {
  return modifiers.contains {
    $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
  }
}

/// True for a `lazy` property. A lazy `@JS` property is read-only from JS: its getter stores the
/// first value as a data property on the JS object, which a setter couldn't write through.
internal func isLazy(_ modifiers: DeclModifierListSyntax) -> Bool {
  return modifiers.contains { $0.name.tokenKind == .keyword(.lazy) }
}

/// True if a trailing occurrence of this parameter may be omitted by the JS caller: it either has a
/// default value (Swift applies it) or is an optional type (an absent slot becomes `nil`). The arity
/// range and the per-arity call branches are derived from this.
internal func isOmittable(_ parameter: FunctionParameterSyntax) -> Bool {
  return hasDefaultValue(parameter) || isOptionalType(parameter.type)
}

/// True if the parameter declares a default value (`b: Int = 5`). An omitted defaulted slot is left
/// out of the call so Swift fills in the default, distinguishing it from an omitted optional slot
/// (passed `nil`).
internal func hasDefaultValue(_ parameter: FunctionParameterSyntax) -> Bool {
  return parameter.defaultValue != nil
}

/// Reads a labeled array-literal argument of an attribute, e.g. `@ExpoModule(classes: [Foo.self, Bar.self])`,
/// and returns the type names referenced (e.g. `["Foo", "Bar"]`). Each element must be a
/// `<TypeName>.self` member-access expression; non-conforming elements are skipped silently.
internal func classListArgument(of attribute: AttributeSyntax, label: String) -> [String] {
  guard let args = attribute.arguments?.as(LabeledExprListSyntax.self) else {
    return []
  }
  for arg in args where arg.label?.text == label {
    guard let array = arg.expression.as(ArrayExprSyntax.self) else {
      return []
    }
    return array.elements.compactMap { element -> String? in
      guard let memberAccess = element.expression.as(MemberAccessExprSyntax.self),
        memberAccess.declName.baseName.text == "self",
        let base = memberAccess.base
      else {
        return nil
      }
      // A bare `CardView.self` has a `DeclReferenceExprSyntax` base, a qualified
      // `Outer.CardView.self` has a `MemberAccessExprSyntax` one, and a bound generic
      // `GenericBox<Int>.self` has a `GenericSpecializationExprSyntax` one. All three name a type
      // the generated code can spell, so take the base verbatim rather than only its last component.
      if base.is(DeclReferenceExprSyntax.self)
        || base.is(MemberAccessExprSyntax.self)
        || base.is(GenericSpecializationExprSyntax.self)
      {
        return base.trimmedDescription
      }
      return nil
    }
  }
  return []
}

/// Returns true if the class's inheritance clause names any of the given identifiers.
/// Matches by base identifier only (also through attributes, parentheses, and protocol compositions
/// like `Module & Sendable`), so `Module`, `ExpoModulesCore.Module`, and `Module<Foo>` all match
/// an entry of "Module".
internal func inheritsFromAny(_ classDecl: ClassDeclSyntax, names: Set<String>) -> Bool {
  guard let inherited = classDecl.inheritanceClause?.inheritedTypes else {
    return false
  }
  return inherited.contains { typeMatchesAnyName($0.type, names: names) }
}

/// Returns true if `type` (unwrapping attributes, parentheses, and protocol compositions `A & B`)
/// contains any type whose base identifier is in `names`.
internal func typeMatchesAnyName(_ type: TypeSyntax, names: Set<String>) -> Bool {
  let type = withoutParentheses(type)
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return typeMatchesAnyName(attributed.baseType, names: names)
  }
  if let composition = type.as(CompositionTypeSyntax.self) {
    return composition.elements.contains { typeMatchesAnyName($0.type, names: names) }
  }
  if let name = baseIdentifier(of: type) {
    return names.contains(name)
  }
  return false
}

/// Returns true when the class's inheritance clause names `ViewState<...>` or `ExpoModulesCore.ViewState<...>`
/// with a generic argument clause. Requiring the generic clause and rejecting other module qualifiers avoids
/// false positives on an unrelated non-generic `protocol ViewState` or `Other.ViewState`.
internal func inheritsFromViewState(_ classDecl: ClassDeclSyntax) -> Bool {
  guard let inherited = classDecl.inheritanceClause?.inheritedTypes else {
    return false
  }
  return inherited.contains { typeMatchesViewState($0.type) }
}

private func typeMatchesViewState(_ type: TypeSyntax) -> Bool {
  let type = withoutParentheses(type)
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return typeMatchesViewState(attributed.baseType)
  }
  if let composition = type.as(CompositionTypeSyntax.self) {
    return composition.elements.contains { typeMatchesViewState($0.type) }
  }
  if let identifier = type.as(IdentifierTypeSyntax.self) {
    return identifier.name.text == "ViewState" && identifier.genericArgumentClause != nil
  }
  if let member = type.as(MemberTypeSyntax.self),
    member.baseType.as(IdentifierTypeSyntax.self)?.name.text == macrosModuleName
  {
    return member.name.text == "ViewState" && member.genericArgumentClause != nil
  }
  return false
}

/// Returns the rightmost identifier of a type, e.g. `Foo` for `Foo`, `Foo` for
/// `Module.Foo`, and nil for composed or generic shapes the macro doesn't need to handle.
internal func baseIdentifier(of type: TypeSyntax) -> String? {
  if let identifier = type.as(IdentifierTypeSyntax.self) {
    return identifier.name.text
  }
  if let member = type.as(MemberTypeSyntax.self) {
    return member.name.text
  }
  return nil
}

/// True if the declaration carries a `@JS` attribute. Works for functions, properties, and inits;
/// returns false for any other decl kind.
internal func memberHasJSAttribute(_ decl: DeclSyntaxProtocol) -> Bool {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    return funcDecl.attributes.firstAttribute(named: "JS") != nil
  }
  if let varDecl = decl.as(VariableDeclSyntax.self) {
    return varDecl.attributes.firstAttribute(named: "JS") != nil
  }
  if let initDecl = decl.as(InitializerDeclSyntax.self) {
    return initDecl.attributes.firstAttribute(named: "JS") != nil
  }
  return false
}

/// True when the class is a module: `@ExpoModule`, or Rex's `@RexModule`, which expands `@ExpoModule` and
/// binds the plain `@JS` members of its class the same way.
internal func isModuleClass(_ classDecl: ClassDeclSyntax) -> Bool {
  return classDecl.attributes.firstAttribute(named: "ExpoModule") != nil
    || classDecl.attributes.firstAttribute(named: "RexModule") != nil  // Rex
}

/// True when `node` is a class with `@ExpoModule`, `@SharedObject` or `@JSClass`, whose macro binds the
/// `@JS` members declared in its body.
internal func isBindingClass(_ node: Syntax?) -> Bool {
  guard let classDecl = node?.as(ClassDeclSyntax.self) else {
    return false
  }
  return isModuleClass(classDecl)
    || classDecl.attributes.firstAttribute(named: "SharedObject") != nil
    || classDecl.attributes.firstAttribute(named: "JSClass") != nil
}

/// True when `node` is an `@ExpoView` class, a UIKit view, whose macro binds its `@JS` members as view
/// members (see `viewMembers(of:macroName:viewAttribute:overridesBase:in:)`).
internal func isUIKitViewClass(_ node: Syntax?) -> Bool {
  return node?.as(ClassDeclSyntax.self)?.attributes.firstAttribute(named: "ExpoView") != nil
}

/// True when `node` is a `@ViewState` class, whose macro binds its `@JS` members onto a SwiftUI view ref.
internal func isViewStateClass(_ node: Syntax?) -> Bool {
  return node?.as(ClassDeclSyntax.self)?.attributes.firstAttribute(named: "ViewState") != nil
}

/// True when `node` is an `@ExpoView` class or a `@ViewState` class, whose macro binds its `@JS` members
/// through `viewMembers(of:macroName:viewAttribute:overridesBase:in:)`.
internal func isViewMemberClass(_ node: Syntax?) -> Bool {
  return isUIKitViewClass(node) || isViewStateClass(node)
}

/// The generic parameter clause of a `@JS` function or initializer, or `nil` when it has none. The
/// binding decodes each argument by its static type, so a generic member can't be bound: `@JS` reports
/// it, and `@ExpoModule` and `@SharedObject` leave it out.
internal func jsGenericParameterClause(of decl: DeclSyntaxProtocol) -> GenericParameterClauseSyntax? {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    return funcDecl.genericParameterClause
  }
  if let initDecl = decl.as(InitializerDeclSyntax.self) {
    return initDecl.genericParameterClause
  }
  return nil
}

/// The generic `where` clause of a `@JS` function or initializer, or `nil` when it has none. A
/// non-generic member on a generic class can still carry a `where` clause constraining enclosing
/// generic parameters, which the synthesized decorator cannot satisfy generically.
internal func jsGenericWhereClause(of decl: DeclSyntaxProtocol) -> GenericWhereClauseSyntax? {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    return funcDecl.genericWhereClause
  }
  if let initDecl = decl.as(InitializerDeclSyntax.self) {
    return initDecl.genericWhereClause
  }
  return nil
}

/// The first variadic parameter (`T...`) of a function or initializer, or `nil` when there is none.
internal func firstVariadicParameter(of decl: DeclSyntaxProtocol) -> FunctionParameterSyntax? {
  let parameters: FunctionParameterListSyntax
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    parameters = funcDecl.signature.parameterClause.parameters
  } else if let initDecl = decl.as(InitializerDeclSyntax.self) {
    parameters = initDecl.signature.parameterClause.parameters
  } else {
    return nil
  }
  return parameters.first { $0.ellipsis != nil }
}

/// The first opaque `some` type inside `type`, or `nil` when there is none.
internal func firstOpaqueSomeType(in type: some SyntaxProtocol) -> SomeOrAnyTypeSyntax? {
  if let someOrAny = type.as(SomeOrAnyTypeSyntax.self),
    someOrAny.someOrAnySpecifier.tokenKind == .keyword(.some)
  {
    return someOrAny
  }
  for child in type.children(viewMode: .sourceAccurate) {
    if let found = firstOpaqueSomeType(in: child) {
      return found
    }
  }
  return nil
}

/// True when a `@JS` declaration uses an opaque `some` type anywhere in its signature (parameters,
/// return type, or property type annotations).
internal func hasOpaqueSomeType(in decl: DeclSyntaxProtocol) -> Bool {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    if funcDecl.signature.parameterClause.parameters.contains(where: { firstOpaqueSomeType(in: $0.type) != nil }) {
      return true
    }
    return funcDecl.signature.returnClause.map { firstOpaqueSomeType(in: $0.type) != nil } ?? false
  }
  if let initDecl = decl.as(InitializerDeclSyntax.self) {
    return initDecl.signature.parameterClause.parameters.contains(where: { firstOpaqueSomeType(in: $0.type) != nil })
  }
  if let varDecl = decl.as(VariableDeclSyntax.self) {
    return varDecl.bindings.contains { binding in
      resolvedTypeAnnotation(of: binding, in: varDecl).map { firstOpaqueSomeType(in: $0.type) != nil } ?? false
    }
  }
  return false
}

/// True when a `@JS` member has an unsupported generic, `where`, variadic, or opaque `some` signature
/// that `JSMacro` diagnoses, so `@ExpoModule`, `@SharedObject`, and `@JSClass` should omit it from
/// bindings and conformance assertions.
internal func hasUnsupportedJSSignature(_ decl: DeclSyntaxProtocol) -> Bool {
  return jsGenericParameterClause(of: decl) != nil
    || jsGenericWhereClause(of: decl) != nil
    || firstVariadicParameter(of: decl) != nil
    || hasOpaqueSomeType(in: decl)
}

/// How a Swift function, initializer, or getter throws, distinguishing `throws(Never)` (non-throwing)
/// and `rethrows` (throws only when a passed closure argument is throwing) from unconditional `throws`.
internal enum ThrowingKind {
  case none
  case always
  case rethrowing

  init(_ throwsClause: ThrowsClauseSyntax?) {
    guard let throwsClause else {
      self = .none
      return
    }
    if throwsClause.throwsSpecifier.tokenKind == .keyword(.rethrows) {
      self = .rethrowing
      return
    }
    if let errorType = throwsClause.type, isNeverType(errorType) {
      self = .none
      return
    }
    self = .always
  }

  /// True when calling the declaration with `parameters[0..<arity]` requires `try`.
  func throwsAtCall(parameters: [FunctionParameterSyntax], arity: Int) -> Bool {
    switch self {
    case .none:
      return false
    case .always:
      return true
    case .rethrowing:
      return parameters.prefix(arity).contains { parameter in
        JSClosureType(SpecifiedType(parameter.type).type)?.isThrowing == true
      }
    }
  }
}

/// True when `type` is `Never` or `Swift.Never` (also inside redundant parentheses).
internal func isNeverType(_ type: TypeSyntax) -> Bool {
  let text = withoutParentheses(type).trimmedDescription
  return text == "Never" || text == "Swift.Never"
}

/// True when the declaration directly carries `@concurrent` (or `@Swift.concurrent`).
internal func hasConcurrentAttribute(_ decl: DeclSyntaxProtocol) -> Bool {
  return memberAttributes(of: decl).contains { element in
    guard let attribute = element.as(AttributeSyntax.self) else {
      return false
    }
    let name = attribute.attributeName.trimmedDescription
    return name == "concurrent" || name == "Swift.concurrent"
  }
}

/// True when `@ExpoModule`, `@SharedObject`, or `@JSClass` should attach `@concurrent` to `member`.
/// Skipped for non-async or non-function members (which `@JS` diagnoses) and when the author already
/// wrote `@concurrent` directly on the member.
internal func shouldStampConcurrent(on member: DeclSyntaxProtocol) -> Bool {
  guard isConcurrentJSMember(member),
    let funcDecl = member.as(FunctionDeclSyntax.self),
    funcDecl.signature.effectSpecifiers?.asyncSpecifier != nil,
    !hasConcurrentAttribute(member)
  else {
    return false
  }
  return true
}

/// Decides whether the macro should stamp `@JavaScriptActor` on a `@JS`-marked member.
/// The macro defers to the user when they've already chosen an isolation:
/// - the member opted out with `@JS(.concurrent)` or already carries `@concurrent`
/// - the member lists `@JS(.withAsync("name"))`, whose variant runs it on the concurrent pool
/// - the `nonisolated` modifier is present on the member
/// - any attribute whose name matches a known global actor (`@MainActor`, `@JavaScriptActor`)
///   or follows the `*Actor` naming convention is present on the member or its enclosing type
/// On a `@SharedObject` class isolated to a global actor, `@JS`
/// properties without `nonisolated` or an explicit global actor still get `@JavaScriptActor`,
/// because JavaScript property accessors always run synchronously on the JavaScript thread.
/// `async` members are stamped too: an `async` function starts its execution on the JS thread and
/// stays there until the first suspension point, where it may hop to another executor.
internal func shouldStampJavaScriptActor(
  on member: DeclSyntaxProtocol,
  enclosedBy enclosing: some DeclGroupSyntax
) -> Bool {
  if isConcurrentJSMember(member) || hasAsyncVariant(member) || hasConcurrentAttribute(member) {
    return false
  }

  let modifiers = memberModifiers(of: member)
  if modifiers.contains(where: { $0.name.text == "nonisolated" }) {
    return false
  }

  let memberAttributes = memberAttributes(of: member)
  if memberAttributes.contains(where: hasGlobalActorShape) {
    return false
  }

  if let classDecl = enclosing.as(ClassDeclSyntax.self),
    classDecl.attributes.firstAttribute(named: "SharedObject") != nil
  {
    if classDecl.attributes.contains(where: hasGlobalActorShape) {
      return member.is(VariableDeclSyntax.self)
    }
  }

  if enclosing.attributes.contains(where: hasGlobalActorShape) {
    return false
  }

  return true
}

/// True when `element` is `@MainActor` (or `@Swift.MainActor`).
internal func isMainActorAttribute(_ element: AttributeListSyntax.Element) -> Bool {
  guard let attribute = element.as(AttributeSyntax.self) else {
    return false
  }
  let name = attribute.attributeName.trimmedDescription
  return name == "MainActor" || name == "Swift.MainActor"
}

/// True when `classDecl` is a `@SharedObject` class whose declaration carries `@MainActor`.
internal func isMainActorSharedObjectClass(_ classDecl: ClassDeclSyntax) -> Bool {
  guard classDecl.attributes.firstAttribute(named: "SharedObject") != nil else {
    return false
  }
  return classDecl.attributes.contains(where: isMainActorAttribute)
}

/// True when a `@MainActor` `@JS` function (on an `@ExpoView` class or a `@SharedObject` class) has a
/// signature that can cross between the JavaScript thread and the main actor: no runtime parameter, no
/// JSI thread-bound types, and no non-`@Sendable` closure parameters. `@JS` reports each violation.
internal func isBindableMainActorFunction(_ funcDecl: FunctionDeclSyntax) -> Bool {
  let parameters = funcDecl.signature.parameterClause.parameters
  return !parameters.contains(where: isRuntimeParameter)
    && !usesJavaScriptThreadBoundType(funcDecl)
    && !parameters.contains(where: isNonSendableClosureParameter)
}

/// True when `funcDecl` in a `@SharedObject` class runs on `@MainActor`, so its `@JS` binding
/// returns a promise and awaits the call on `@MainActor`.
internal func isMainActorSharedObjectFunction(
  _ funcDecl: FunctionDeclSyntax,
  in classDecl: ClassDeclSyntax
) -> Bool {
  guard classDecl.attributes.firstAttribute(named: "SharedObject") != nil else {
    return false
  }
  if isScriptMember(funcDecl) || isConcurrentJSMember(funcDecl) || hasConcurrentAttribute(funcDecl) {
    return false
  }
  if funcDecl.attributes.contains(where: isMainActorAttribute) {
    return true
  }
  if runsOnJavaScriptThread(funcDecl) || funcDecl.attributes.contains(where: hasGlobalActorShape) {
    return false
  }
  return isMainActorSharedObjectClass(classDecl)
}

/// True when `initDecl` in a `@SharedObject` class is isolated to `@MainActor` (explicitly or
/// inherited from the class without `nonisolated` or another global actor).
internal func isMainActorSharedObjectInitializer(
  _ initDecl: InitializerDeclSyntax,
  in classDecl: ClassDeclSyntax
) -> Bool {
  guard classDecl.attributes.firstAttribute(named: "SharedObject") != nil else {
    return false
  }
  if initDecl.attributes.contains(where: isMainActorAttribute) {
    return true
  }
  if initDecl.modifiers.contains(where: { $0.name.tokenKind == .keyword(.nonisolated) })
    || initDecl.attributes.contains(where: hasGlobalActorShape)
  {
    return false
  }
  return isMainActorSharedObjectClass(classDecl)
}

private func memberModifiers(of decl: DeclSyntaxProtocol) -> DeclModifierListSyntax {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    return funcDecl.modifiers
  }
  if let varDecl = decl.as(VariableDeclSyntax.self) {
    return varDecl.modifiers
  }
  if let initDecl = decl.as(InitializerDeclSyntax.self) {
    return initDecl.modifiers
  }
  return DeclModifierListSyntax()
}

internal func memberAttributes(of decl: DeclSyntaxProtocol) -> AttributeListSyntax {
  if let funcDecl = decl.as(FunctionDeclSyntax.self) {
    return funcDecl.attributes
  }
  if let varDecl = decl.as(VariableDeclSyntax.self) {
    return varDecl.attributes
  }
  if let initDecl = decl.as(InitializerDeclSyntax.self) {
    return initDecl.attributes
  }
  return AttributeListSyntax()
}

internal func hasGlobalActorShape(_ element: AttributeListSyntax.Element) -> Bool {
  guard let attribute = element.as(AttributeSyntax.self) else {
    return false
  }
  let name = attribute.attributeName.trimmedDescription
  return name.hasSuffix("Actor")
}

/// The Swift default type of a literal expression (`String`, `Double`, `Int`, or `Bool`, including
/// signed numeric literals such as `-1` or `-2.5`), or `nil` when the expression isn't one of those
/// literals. Used to recover a property's type when it has no annotation but does have a literal
/// default (`var name = "foo"` -> `String`). This matches the type Swift itself would infer for the
/// same un-annotated declaration; expressions whose type a syntactic macro can't know (function
/// calls, collection literals, member access) return `nil`.
internal func inferredLiteralType(of expression: ExprSyntax) -> String? {
  if let prefix = expression.as(PrefixOperatorExprSyntax.self),
    prefix.operator.text == "-" || prefix.operator.text == "+"
  {
    if prefix.expression.is(FloatLiteralExprSyntax.self) {
      return "Double"
    }
    if prefix.expression.is(IntegerLiteralExprSyntax.self) {
      return "Int"
    }
    return nil
  }
  if expression.is(StringLiteralExprSyntax.self) {
    return "String"
  }
  if expression.is(FloatLiteralExprSyntax.self) {
    return "Double"
  }
  if expression.is(IntegerLiteralExprSyntax.self) {
    return "Int"
  }
  if expression.is(BooleanLiteralExprSyntax.self) {
    return "Bool"
  }
  return nil
}

/// The module that declares the Expo macros and attributes, which an attribute may be qualified
/// with, such as `@ExpoModulesCore.JS` or `@ExpoModulesCore.ExpoView<CardProps>`.
private let macrosModuleName = "ExpoModulesCore"

/// The attribute's unqualified name, ignoring any generic arguments and a leading `ExpoModulesCore.`
/// qualifier. Other module qualifiers stay intact so `@OtherModule.JS` does not match `JS`.
internal func expoAttributeName(of attribute: AttributeSyntax) -> String {
  if let identifier = attribute.attributeName.as(IdentifierTypeSyntax.self) {
    return identifier.name.text
  }
  if let member = attribute.attributeName.as(MemberTypeSyntax.self),
    member.baseType.as(IdentifierTypeSyntax.self)?.name.text == macrosModuleName
  {
    return member.name.text
  }
  return attribute.attributeName.trimmedDescription
}

extension AttributeListSyntax {
  internal func firstAttribute(named name: String) -> AttributeSyntax? {
    for element in self {
      if let attr = element.as(AttributeSyntax.self),
        expoAttributeName(of: attr) == name
      {
        return attr
      }
    }
    return nil
  }
}

/// A type spelled so it's valid in expression or metatype position (before `.decode`/`.encode`/`.self`).
/// Implicitly-unwrapped optionals (`T!`, `(T!)`) are only allowed in type-annotation position, so they
/// are rewritten to `T?`. Wildcard-labeled single-element parentheses (`(_: T)`, `(_: T)?`) are
/// illegal in expression position and are unwrapped. Existential (`any P`) and protocol composition
/// (`A & B`) types need parentheses before a member access or `.self`. Other type spellings pass
/// through unchanged.
internal func expressionType(_ type: String) -> String {
  let parsed = TypeSyntax(stringLiteral: type)
  let inner = withoutParentheses(parsed)
  if let implicitlyUnwrapped = inner.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
    return "\(optionalOperandType(implicitlyUnwrapped.wrappedType))?"
  }
  if let optional = inner.as(OptionalTypeSyntax.self), containsWildcardParenLabel(optional.wrappedType) {
    return "\(optionalOperandType(optional.wrappedType))?"
  }
  if inner.is(SomeOrAnyTypeSyntax.self) || inner.is(CompositionTypeSyntax.self) || inner.is(FunctionTypeSyntax.self) {
    return "(\(inner.trimmedDescription))"
  }
  if containsWildcardParenLabel(parsed) {
    return inner.trimmedDescription
  }
  return type
}

/// Formats `type` so a trailing `?` attaches to the whole type and no wildcard-labeled single-element
/// parentheses (`(_: T)`) or implicitly-unwrapped optionals (`T!`) remain.
private func optionalOperandType(_ type: TypeSyntax) -> String {
  let unwrapped = withoutParentheses(type)
  if let implicitlyUnwrapped = unwrapped.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
    return "\(optionalOperandType(implicitlyUnwrapped.wrappedType))?"
  }
  if let optional = unwrapped.as(OptionalTypeSyntax.self) {
    return "\(optionalOperandType(optional.wrappedType))?"
  }
  if unwrapped.is(SomeOrAnyTypeSyntax.self) || unwrapped.is(CompositionTypeSyntax.self)
    || unwrapped.is(FunctionTypeSyntax.self)
  {
    return "(\(unwrapped.trimmedDescription))"
  }
  return unwrapped.trimmedDescription
}

/// True when `type` has any enclosing single-element parenthesized layer written with a wildcard
/// label (`(_: T)`), directly or beneath trailing optionals (`(_: T)?`, `(_: T)!`).
private func containsWildcardParenLabel(_ type: TypeSyntax) -> Bool {
  if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first,
    only.firstName == nil || only.firstName?.tokenKind == .wildcard
  {
    if only.firstName?.tokenKind == .wildcard {
      return true
    }
    return containsWildcardParenLabel(only.type)
  }
  if let optional = type.as(OptionalTypeSyntax.self) {
    return containsWildcardParenLabel(optional.wrappedType)
  }
  if let implicitlyUnwrapped = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
    return containsWildcardParenLabel(implicitlyUnwrapped.wrappedType)
  }
  return false
}

/// The decode expression for a boundary type read from `valueExpression` (a `JavaScriptBorrowedValue`),
/// as it appears after `try`. A type that mentions `Any` can't conform to `JavaScriptDecodable`, so it
/// decodes through the `JavaScriptValue` free-form methods its `freeForm` conversion names, and a tuple
/// through the `JavaScriptValue` tuple methods (see `TupleConversion`); every other type decodes through
/// its own static `decode`, spelled in expression position (`T!` rewritten to `T?`).
internal func decodeCall(
  _ type: String,
  freeForm: FreeFormConversion?,
  from valueExpression: String,
  in runtime: String = "runtime"
) -> String {
  if let freeForm {
    return freeForm.decodeExpression(of: valueExpression, as: expressionType(type), in: runtime)
  }
  if let tuple = tupleConversion(of: type) {
    return tuple.decodeExpression(of: valueExpression, in: runtime)
  }
  return "\(expressionType(type)).decode(\(valueExpression), in: \(runtime))"
}

/// The encode expression for the native value `valueExpression` of a boundary type, as it appears
/// after `try`. The counterpart of `decodeCall`: a type that mentions `Any` encodes through the
/// `JavaScriptValue` free-form methods, a tuple through the `JavaScriptValue` tuple methods, and every
/// other type through its own static `encode`.
internal func encodeCall(_ type: String, freeForm: FreeFormConversion?, of valueExpression: String) -> String {
  if let freeForm {
    return freeForm.encodeExpression(of: valueExpression)
  }
  if let tuple = tupleConversion(of: type) {
    return tuple.encodeExpression(of: valueExpression)
  }
  return "\(expressionType(type)).encode(\(valueExpression), in: runtime)"
}

// MARK: - Escaped names

/// `name` without the backticks that escape it: `` `default` `` becomes `default`. Swift needs the
/// backticks in every identifier position, but a name JavaScript sees (a JS member name, an event
/// name, a record key) is the bare name.
public func withoutBackticks(_ name: String) -> String {
  var name = Substring(name)
  while name.first == "`" {
    name.removeFirst()
  }
  while name.last == "`" {
    name.removeLast()
  }
  return String(name)
}

/// Formats an identifier for argument-label position (`foo(label: value)`). Swift rejects
/// backtick-escaped keywords in argument lists except `inout` and `_`, which cannot appear
/// unescaped, and raw identifiers (such as non-ASCII or punctuation spellings) keep their backticks.
internal func argumentLabel(for name: String) -> String {
  let bare = withoutBackticks(name)
  guard bare != name, bare != "inout", bare != "_",
    let first = bare.first, first.isASCII && (first.isLetter || first == "_"),
    bare.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
  else {
    return name
  }
  return bare
}

/// A generated identifier built from a member's name, such as `countDescriptor` from `count`. The
/// affixes join the bare name, and an escaped name keeps the backticks around the whole result
/// (`` `class` `` gives `` `classDescriptor` ``), since the bare name may not be an identifier on
/// its own.
internal func derivedIdentifier(from name: String, prefix: String = "", suffix: String = "") -> String {
  let bareName = withoutBackticks(name)
  let identifier = prefix + bareName + suffix
  return bareName == name ? identifier : "`\(identifier)`"
}

// MARK: - @JS property collection

/// Collects the `@JS var` bindings of a declaration into `JSProperty` values for direct JSI binding.
/// Shared between `@ExpoModule` and `@SharedObject`: the resulting properties are receiver-agnostic,
/// and the decorator that emits them picks the receiver (module `self` vs. shared-object `_self`).
/// `originalVarDecl` carries the source-attached tokens before `TupleTypeAliases` rewriting so
/// collision sorting and diagnostics preserve exact source locations.
internal func collectProperties(
  varDecl: VariableDeclSyntax,
  attribute: AttributeSyntax,
  originalVarDecl: VariableDeclSyntax? = nil
) -> [JSProperty] {
  // A `let` is never settable; only `var` bindings can carry a setter. A property whose getter caches
  // its first value is read-only too.
  let isVar = varDecl.bindingSpecifier.tokenKind == .keyword(.var)
  let cachesValue = isLazy(varDecl.modifiers) || hasCachedOption(attribute)
  let originalBindings = Array((originalVarDecl ?? varDecl).bindings)

  return varDecl.bindings.enumerated().compactMap { index, binding in
    guard let ident = binding.pattern.as(IdentifierPatternSyntax.self) else {
      return nil
    }
    let key = JSMemberKey(attribute: attribute, defaultName: withoutBackticks(ident.identifier.text))
    guard let scripts = propertyScripts(of: binding, in: varDecl, functionName: key.functionName) else {
      return nil
    }
    let originalToken =
      originalBindings.indices.contains(index)
      ? (originalBindings[index].pattern.as(IdentifierPatternSyntax.self)?.identifier ?? ident.identifier)
      : ident.identifier
    let swiftName = ident.identifier.text
    let typeAnnotation = resolvedTypeAnnotation(of: binding, in: varDecl)
    // Prefer the explicit (or shared trailing) annotation; recover the type from a literal default
    // (`var x = false`) when there's none. `nil` falls back to inference at the use site.
    let valueType =
      typeAnnotation?.type.trimmedDescription
      ?? binding.initializer.flatMap { inferredLiteralType(of: $0.value) }
    return JSProperty(
      swiftName: swiftName,
      key: key,
      valueType: valueType,
      // A literal-inferred type never mentions `Any`, so only an explicit annotation can be free-form.
      freeForm: typeAnnotation.flatMap { freeFormConversion(of: $0.type) },
      isSettable: scripts.getter != nil ? scripts.setter != nil : isVar && !cachesValue && bindingIsSettable(binding),
      // A property written in JavaScript doesn't take `.cached`, which `@JS` reports.
      cachesValue: scripts.getter == nil && cachesValue,
      getterThrows: getterThrows(binding),
      nameToken: originalToken,
      getterScript: scripts.getter,
      setterScript: scripts.setter
    )
  }
}

/// The evaluated sources of a property binding written in JavaScript (see `propertyScriptCalls`), both
/// `nil` for a binding written in Swift, or `nil` when the class macro leaves the binding out: one that
/// uses `#script` in any other way, in a declaration with more than one binding, or with a script that
/// isn't a string literal. Those are reported by the class macro or by `#script`. The getter and the
/// setter are named as JavaScript names accessors, `get` or `set` and `functionName`, such as `get tag`.
private func propertyScripts(
  of binding: PatternBindingSyntax,
  in varDecl: VariableDeclSyntax,
  functionName: String
) -> (getter: String?, setter: String?)? {
  guard varDecl.bindings.count == 1, let calls = propertyScriptCalls(binding) else {
    return containsScriptCall(binding) ? nil : (nil, nil)
  }
  guard let getter = evaluatedScriptLiteralContent(of: calls.getter, name: "get \(functionName)", parameters: [])
  else {
    return nil
  }
  guard let setterCall = calls.setter else {
    return (getter, nil)
  }
  let setterName = "set \(functionName)"
  guard
    let setter = evaluatedScriptLiteralContent(
      of: setterCall.call,
      name: setterName,
      parameters: [setterCall.parameter]
    )
  else {
    return nil
  }
  return (getter, setter)
}

/// Whether the `get` accessor of a computed property can throw. A shorthand getter, a stored property,
/// or a `throws(Never)` getter cannot throw.
internal func getterThrows(_ binding: PatternBindingSyntax) -> Bool {
  guard case .accessors(let accessors) = binding.accessorBlock?.accessors else {
    return false
  }
  return accessors.contains {
    $0.accessorSpecifier.tokenKind == .keyword(.get)
      && ThrowingKind($0.effectSpecifiers?.throwsClause) != .none
  }
}

/// The `async` specifier of a computed property's `get` accessor, or `nil` when it isn't `async`.
internal func asyncGetterSpecifier(_ binding: PatternBindingSyntax) -> TokenSyntax? {
  guard case .accessors(let accessors) = binding.accessorBlock?.accessors else {
    return nil
  }
  for accessor in accessors where accessor.accessorSpecifier.tokenKind == .keyword(.get) {
    if let asyncSpecifier = accessor.effectSpecifiers?.asyncSpecifier {
      return asyncSpecifier
    }
  }
  return nil
}

/// Whether any binding of a variable declaration has an `async` getter.
internal func hasAsyncGetter(_ varDecl: VariableDeclSyntax) -> Bool {
  return varDecl.bindings.contains { asyncGetterSpecifier($0) != nil }
}

/// Returns `classDecl` with `clause` inserted as its inheritance clause, moving the trailing trivia
/// of the preceding token (`genericParameterClause` when present, else `name`) onto `clause` so the
/// spacing before `{` or `where` stays intact.
internal func insertingInheritanceClause(
  _ clause: InheritanceClauseSyntax,
  into classDecl: ClassDeclSyntax
) -> ClassDeclSyntax {
  if let genericParameterClause = classDecl.genericParameterClause {
    return
      classDecl
      .with(\.genericParameterClause, genericParameterClause.with(\.trailingTrivia, []))
      .with(\.inheritanceClause, clause.with(\.trailingTrivia, genericParameterClause.trailingTrivia))
  }
  let name = classDecl.name
  return
    classDecl
    .with(\.name, name.with(\.trailingTrivia, []))
    .with(\.inheritanceClause, clause.with(\.trailingTrivia, name.trailingTrivia))
}

/// Returns `structDecl` with `clause` inserted as its inheritance clause, moving the trailing trivia
/// of the preceding token (`genericParameterClause` when present, else `name`) onto `clause` so the
/// spacing before `{` or `where` stays intact.
internal func insertingInheritanceClause(
  _ clause: InheritanceClauseSyntax,
  into structDecl: StructDeclSyntax
) -> StructDeclSyntax {
  if let genericParameterClause = structDecl.genericParameterClause {
    return
      structDecl
      .with(\.genericParameterClause, genericParameterClause.with(\.trailingTrivia, []))
      .with(\.inheritanceClause, clause.with(\.trailingTrivia, genericParameterClause.trailingTrivia))
  }
  let name = structDecl.name
  return
    structDecl
    .with(\.name, name.with(\.trailingTrivia, []))
    .with(\.inheritanceClause, clause.with(\.trailingTrivia, name.trailingTrivia))
}

/// Whether a `var` binding is settable from JS. A stored property (no accessor block) is settable;
/// a computed property is settable only when it declares an explicit `set` accessor. A getter-only
/// computed property (`{ get }` or a single getter body) stays read-only. `willSet`/`didSet`
/// observers imply stored storage, which is also settable.
internal func bindingIsSettable(_ binding: PatternBindingSyntax) -> Bool {
  guard let accessorBlock = binding.accessorBlock else {
    return true
  }
  switch accessorBlock.accessors {
  case .accessors(let accessors):
    return accessors.contains { accessor in
      switch accessor.accessorSpecifier.tokenKind {
      case .keyword(.set), .keyword(.willSet), .keyword(.didSet):
        return true
      default:
        return false
      }
    }
  case .getter:
    return false
  }
}

/// True if the variable declaration carries a modifier that excludes it from being a stored property
/// of the surface: `static`, `class` (type-level storage), `private`, `fileprivate`, or `lazy`.
/// When `excludePrivateSet` is `false` (used by `@Record`), `private(set)` and `fileprivate(set)`
/// are not excluded because the property's getter is readable and the synthesized initializer sits
/// inside the type body.
internal func isExcludedByModifier(
  _ modifiers: DeclModifierListSyntax,
  excludePrivateSet: Bool = true
) -> Bool {
  for modifier in modifiers {
    switch modifier.name.tokenKind {
    case .keyword(.static), .keyword(.class), .keyword(.lazy):
      return true
    case .keyword(.private), .keyword(.fileprivate):
      if excludePrivateSet || modifier.detail == nil {
        return true
      }
    default:
      continue
    }
  }
  return false
}

/// `base`, or `base` with the lowest number after it that gives a bare name not in `names`.
/// Backticks on `base` are preserved, with any numeric suffix placed inside them.
internal func unusedName(_ base: String, in names: Set<String>) -> String {
  let bare = withoutBackticks(base)
  let isEscaped = bare != base
  if !names.contains(bare) {
    return base
  }
  var number = 1
  while names.contains("\(bare)\(number)") {
    number += 1
  }
  return isEscaped ? "`\(bare)\(number)`" : "\(bare)\(number)"
}

/// Bare identifier names of all non-type value, function, and enum-case members declared in
/// `declaration` (including `private`, `static`, computed, and `#if`-wrapped members). Used to
/// detect identifiers that shadow global or module types in expression position inside synthesized
/// methods.
internal func declaredValueAndFunctionMemberNames(in declaration: some DeclGroupSyntax) -> Set<String> {
  var names: Set<String> = []
  for member in flattenedMembers(declaration.memberBlock.members) {
    if let varDecl = member.decl.as(VariableDeclSyntax.self) {
      for binding in varDecl.bindings {
        collectPatternIdentifierNames(in: binding.pattern, into: &names)
      }
    } else if let funcDecl = member.decl.as(FunctionDeclSyntax.self) {
      names.insert(withoutBackticks(funcDecl.name.text))
    } else if let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) {
      for element in caseDecl.elements {
        names.insert(withoutBackticks(element.name.text))
      }
    }
  }
  return names
}

private func collectPatternIdentifierNames(in pattern: PatternSyntax, into names: inout Set<String>) {
  if let ident = pattern.as(IdentifierPatternSyntax.self) {
    names.insert(withoutBackticks(ident.identifier.text))
  } else if let tuple = pattern.as(TuplePatternSyntax.self) {
    for element in tuple.elements {
      collectPatternIdentifierNames(in: element.pattern, into: &names)
    }
  } else if let binding = pattern.as(ValueBindingPatternSyntax.self) {
    collectPatternIdentifierNames(in: binding.pattern, into: &names)
  }
}

/// Bare identifier names appearing in `expression` (with backticks stripped), used to avoid
/// shadowing symbols referenced by property default-value expressions in generated methods.
internal func identifierNames(in expression: ExprSyntax) -> [String] {
  return expression.tokens(viewMode: .sourceAccurate).compactMap { token in
    guard case .identifier(let text) = token.tokenKind else {
      return nil
    }
    return withoutBackticks(text)
  }
}

/// True when `type` spells `Void`, `Swift.Void`, or `()` (also inside redundant parentheses).
internal func isVoidTypeSyntax(_ type: TypeSyntax) -> Bool {
  let inner = withoutParentheses(type)
  if let tuple = inner.as(TupleTypeSyntax.self) {
    return tuple.elements.isEmpty
  }
  let text = inner.trimmedDescription
  return text == "Void" || text == "Swift.Void"
}

/// Canonical syntactic key for comparing whether two type spellings denote the same Swift type
/// (normalizing whitespace, redundant parentheses, optional/array/dictionary sugar vs generic forms,
/// `()` vs `Void`, wildcard tuple labels, backticks, and standard `Swift.*` / `CoreGraphics.CGFloat`
/// / `ExpoModulesCore.JavaScriptValue` qualifiers).
internal func canonicalTypeKey(_ type: TypeSyntax) -> String {
  let inner = withoutParentheses(type)
  if let attributed = inner.as(AttributedTypeSyntax.self),
    attributed.attributes.isEmpty && attributed.specifiers.isEmpty
  {
    return canonicalTypeKey(attributed.baseType)
  }
  if let wrapped = optionalWrappedType(inner) {
    return "Optional<\(canonicalTypeKey(wrapped))>"
  }
  if let element = arrayElementType(inner) {
    return "Array<\(canonicalTypeKey(element))>"
  }
  if let (key, value) = dictionaryKeyValueTypes(inner) {
    return "Dictionary<\(canonicalTypeKey(key)),\(canonicalTypeKey(value))>"
  }
  if let element = setElementType(inner) {
    return "Set<\(canonicalTypeKey(element))>"
  }
  if let tuple = inner.as(TupleTypeSyntax.self) {
    if tuple.elements.isEmpty {
      return "Void"
    }
    let elements = tuple.elements.map { element -> String in
      let label: String
      if let firstName = element.firstName, firstName.tokenKind != .wildcard {
        label = "\(withoutBackticks(firstName.text)):"
      } else {
        label = ""
      }
      return "\(label)\(canonicalTypeKey(element.type))"
    }
    return "(\(elements.joined(separator: ",")))"
  }
  if let identifier = inner.as(IdentifierTypeSyntax.self) {
    let name = withoutBackticks(identifier.name.text)
    return canonicalNominalKey(name: name, generics: identifier.genericArgumentClause)
  }
  if let member = inner.as(MemberTypeSyntax.self) {
    let name = withoutBackticks(member.name.text)
    if let baseId = member.baseType.as(IdentifierTypeSyntax.self), baseId.genericArgumentClause == nil {
      let base = withoutBackticks(baseId.name.text)
      if base == "Swift" && knownSwiftTypeNames.contains(name) {
        return canonicalNominalKey(name: name, generics: member.genericArgumentClause)
      }
      if (base == "CoreGraphics" || base == "CoreFoundation") && name == "CGFloat",
        member.genericArgumentClause == nil
      {
        return "CGFloat"
      }
      if (base == "ExpoModulesCore" || base == "ExpoModulesJSI") && name == "JavaScriptValue",
        member.genericArgumentClause == nil
      {
        return "JavaScriptValue"
      }
    }
    let qualified = "\(canonicalTypeKey(member.baseType)).\(name)"
    return canonicalNominalKey(name: qualified, generics: member.genericArgumentClause)
  }
  return inner.trimmedDescription.filter { !$0.isWhitespace }
}

private let knownSwiftTypeNames: Set<String> = [
  "Any", "Array", "Bool", "Dictionary", "Double", "Float", "Float16",
  "Int", "Int8", "Int16", "Int32", "Int64", "Never", "Optional", "Set",
  "String", "UInt", "UInt8", "UInt16", "UInt32", "UInt64", "Void",
]

private func canonicalNominalKey(name: String, generics: GenericArgumentClauseSyntax?) -> String {
  guard let generics else {
    return name
  }
  let args = generics.arguments.map { arg -> String in
    if case .type(let argType) = arg.argument {
      return canonicalTypeKey(argType)
    }
    return arg.trimmedDescription.filter { !$0.isWhitespace }
  }
  return "\(name)<\(args.joined(separator: ","))>"
}

/// True if the type's inheritance clause already lists a protocol with the given name. Matches
/// either the bare identifier (`Record`) or a qualified member access ending in the name
/// (`ExpoModulesCore.Record`), also with `nonisolated` or an attribute such as `@preconcurrency`
/// before it. Used by the extension macros to skip a conformance the author already spelled out.
/// Works for `struct`, `class`, and `enum` declarations; any other declaration kind has no
/// inheritance clause to read and reports `false`.
internal func inheritsProtocol(named name: String, in declaration: some DeclGroupSyntax) -> Bool {
  let inheritanceClause: InheritanceClauseSyntax?
  if let structDecl = declaration.as(StructDeclSyntax.self) {
    inheritanceClause = structDecl.inheritanceClause
  } else if let classDecl = declaration.as(ClassDeclSyntax.self) {
    inheritanceClause = classDecl.inheritanceClause
  } else if let enumDecl = declaration.as(EnumDeclSyntax.self) {
    inheritanceClause = enumDecl.inheritanceClause
  } else {
    return false
  }
  guard let inherited = inheritanceClause?.inheritedTypes else {
    return false
  }
  return inherited.contains { typeMatchesAnyName($0.type, names: [name]) }
}

/// The members of a type body in source order, with the members of every `#if` clause in place of
/// the conditional declaration. The original conditions remain in the source; this is only for
/// discovering declarations that exist in one or more compilation configurations.
internal func flattenedMembers(_ members: MemberBlockItemListSyntax) -> [MemberBlockItemSyntax] {
  return members.flatMap { member -> [MemberBlockItemSyntax] in
    guard let ifConfig = member.decl.as(IfConfigDeclSyntax.self) else {
      return [member]
    }
    return ifConfig.clauses.flatMap { clause -> [MemberBlockItemSyntax] in
      guard case .decls(let declarations) = clause.elements else {
        return []
      }
      return flattenedMembers(declarations)
    }
  }
}
