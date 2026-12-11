import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Member and extension macro applied to an `ExpoNativeView` subclass or to a SwiftUI view struct, binding it to its
/// props type. The class form:
///
///   @ExpoView<CardProps>
///   final class CardView: ExpoNativeView {
///     func didUpdateProps(_ diff: CardProps.Diff) {
///       if diff.changed(.color) {
///         backgroundColor = props.color
///       }
///     }
///   }
///
/// The props type is the attribute's **generic argument**, so it sits in type position: no
/// `.self` metatype to write, and the macro reads it straight off the attribute's
/// `genericArgumentClause`. Core's declaration constrains the parameter
/// (`macro ExpoView<Props: AnyViewProps>()`), so passing a type that isn't a props type is a
/// compile error at the author's own line ("requires that 'X' conform to 'AnyViewProps'")
/// rather than a macro diagnostic. This macro therefore validates nothing about the props type.
///
/// The expansion is a typealias and a conformance:
///
///   public typealias Props = CardProps
///   extension CardView: AnyNativeUIKitView {}
///
/// The struct form is a SwiftUI view. Core keeps the props, the React children and the app context, and creates the
/// struct again with them. The macro adds the props and the children as constants, the app context as a property, and
/// the initializer that core calls:
///
///   @ExpoView<SliderProps>
///   struct SliderView: View {
///     var body: some View {
///       Slider(value: .constant(props.value))
///     }
///   }
///
/// expands to:
///
///   public typealias Props = SliderProps
///   public let props: Props
///   public let children: ExpoSwiftUI.Children
///   public weak let appContext: AppContext?
///   public init(props: Props, children: ExpoSwiftUI.Children, appContext: AppContext? = nil) {
///     self.props = props
///     self.children = children
///     self.appContext = appContext
///   }
///   extension SliderView: AnyNativeSwiftUIView {}
///
/// The app context is a stored property, not an `@Environment` value, because a parent view can also call a method of
/// a child's struct outside of `body`, where an environment value reads `nil`. The reference is weak, like
/// `ExpoNativeView.appContext`, so that a view doesn't keep the app context alive. `weak let` needs Swift 6.3 in the
/// module that uses the macro, and expo-modules-core already uses `weak let` itself. The `nil` default lets a SwiftUI
/// preview create the view with `SliderView(props:children:)`.
///
/// The struct must name `View` in its inheritance clause, and it can't declare members with these names.
/// The view registers under its class name. Pass `@ExpoView<CardProps>("FancyCard")` to override it,
/// and the expansion also gets a `_jsName` static that core reads in place of the class name:
///
///   public nonisolated static let _jsName = "FancyCard"
///
/// There is **no view definition**: no `ViewDefinition`, no `View(…) { }` builder, no `Props(_:)` or
/// `Events(_:)` element. Core reaches the view through the conformance to `AnyNativeUIKitView` or
/// `AnyNativeSwiftUIView`, which refine `AnyNativeView`: it reads the props type from the `Props`
/// typealias, which satisfies the protocol's associated type, and the
/// event names from the props type's own `_eventNames` (synthesized by `@ViewProps`). Both are
/// static, so no builder has to be evaluated.
///
/// Props reach a view through Fabric's mounting layer, not a JS call, so a view's runtime entry point for props
/// is the props update hook. A UIKit view that has `@JS` members also gets `_hasJSMembers` and
/// `_decorateView(prototype:in:)`, which binds them, like `_decorateModule` and `_decorateClass` do, into the
/// object that the React component of the view adds to the prototype chain of each host instance (see
/// `viewMembers(of:viewAttribute:in:)`). As a member attribute macro, it adds `@JavaScriptActor` to the computed `@JS` properties
/// and `let`s of a UIKit view, and `@_MutexStored` to its `nonisolated` stored `@JS` properties, because
/// JavaScript reads and writes them synchronously on the JavaScript thread (see
/// `viewMemberAttribute(for:in:viewAttribute:)`).
///
/// `didUpdateProps` is an `AnyNativeUIKitView` requirement with a default in core, not synthesized here.
/// It isn't an `override`: `ExpoNativeView` has no such method, because its parameter type depends on
/// the props type.
public struct ExpoViewMacro: MemberMacro, ExtensionMacro, MemberAttributeMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    if let structDecl = declaration.as(StructDeclSyntax.self) {
      return try swiftUIViewMembers(of: node, structDecl: structDecl, in: context)
    }
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      throw MacroExpansionErrorMessage("@ExpoView can only be applied to a class or a struct")
    }

    guard inheritsFromAny(classDecl, names: expoViewBaseClassNames) else {
      throw DiagnosticsError(diagnostics: [missingBaseClassDiagnostic(for: classDecl)])
    }

    // A generic view can't be registered: `@ExpoModule(views: [CardView.self])` on a generic type
    // fails with "generic parameter 'T' could not be inferred", and the props type ignores the
    // parameter anyway. Reject it here, at the author's line, rather than at the registration site.
    // `@ViewProps` rejects generic props types for the same reason.
    if classDecl.genericParameterClause != nil {
      throw MacroExpansionErrorMessage(
        "@ExpoView does not support generic classes: a view registered with @ExpoModule(views:) must be concrete"
      )
    }

    // The expansion is a `Props` typealias, so a member of that name already on the class collides.
    // Left alone, the compiler reports "invalid redeclaration of 'Props'" positioned inside the
    // macro expansion, which is code the author never wrote. Name it here instead.
    if let existing = existingTypeMemberKind(named: "Props", in: classDecl.memberBlock) {
      throw MacroExpansionErrorMessage(
        "@ExpoView synthesizes a `Props` typealias, but this class already declares a \(existing) named 'Props'. Rename it"
      )
    }

    // The props type is the attribute's generic argument. Core's declaration is generic, so a bare
    // `@ExpoView` never reaches expansion: it fails type-checking first with "generic parameter
    // 'Props' could not be inferred". This diagnostic covers the case where the macro is declared
    // differently than core declares it, so the author still gets a message naming the attribute.
    guard let genericArgs = genericArguments(of: node) else {
      throw MacroExpansionErrorMessage(
        "@ExpoView requires its props type as a generic argument, as in `@ExpoView<MyViewProps>`"
      )
    }
    if let stateType = genericArgs.state {
      throw MacroExpansionErrorMessage(
        "@ExpoView<Props, State> applies only to a SwiftUI view struct: a UIKit view class holds its own state and @JS members directly. Remove the second generic argument '\(stateType)'"
      )
    }
    let propsType = genericArgs.props

    // Reported without throwing, so the class still gets its members and conformance.
    diagnoseNameArgument(of: node, in: context)
    if let diagnostic = didUpdatePropsDiagnostic(in: classDecl.memberBlock, propsType: propsType) {
      context.diagnose(diagnostic)
    }

    var emitted: [DeclSyntax] = [
      """
      public typealias Props = \(raw: propsType)
      """
    ]

    // `AnyNativeView` defaults `_jsName` to the type name, so it's emitted only for an override.
    // `nonisolated`, because the protocol is `@MainActor` and core reads the name off the main actor.
    if let jsName = jsNameArgument(of: node) {
      emitted.append("public nonisolated static let _jsName = \"\(raw: jsName)\"")
    }
    emitted.append(contentsOf: viewMembers(of: classDecl, viewAttribute: node, in: context))
    return emitted
  }

  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    // A type that the member macro rejects gets no conformance either: the member macro has already
    // reported the error, and a conformance without the `Props` typealias would only add a second
    // error about the associated type.
    let conformance: String
    if let structDecl = declaration.as(StructDeclSyntax.self) {
      guard let genericArgs = genericArguments(of: node),
        isValidSwiftUIView(structDecl, hasState: genericArgs.state != nil)
      else {
        return []
      }
      conformance = swiftUIViewProtocolName
    } else if let classDecl = declaration.as(ClassDeclSyntax.self),
      inheritsFromAny(classDecl, names: expoViewBaseClassNames),
      classDecl.genericParameterClause == nil,
      existingTypeMemberKind(named: "Props", in: classDecl.memberBlock) == nil,
      let genericArgs = genericArguments(of: node),
      genericArgs.state == nil
    {
      conformance = uiKitViewProtocolName
    } else {
      return []
    }
    guard protocols.contains(where: { baseIdentifier(of: $0) == conformance }),
      !inheritsProtocol(named: conformance, in: declaration)
    else {
      return []
    }
    let ext: DeclSyntax = """
      extension \(type.trimmed): \(raw: conformance) {}
      """
    guard let extDecl = ext.as(ExtensionDeclSyntax.self) else {
      return []
    }
    return [extDecl]
  }
}

extension ExpoViewMacro {
  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingAttributesFor member: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [AttributeSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self),
      let attribute = viewMemberAttribute(for: member, in: classDecl, viewAttribute: node)
    else {
      return []
    }
    return [attribute]
  }
}

// MARK: - didUpdateProps

/// The warning for `didUpdateProps` methods of which none matches the `AnyNativeUIKitView` requirement, attached to the
/// first one, or `nil` when one matches or there is none. Core calls the requirement. A method with another parameter
/// label or type, with `async` or `throws`, with a result or with generic parameters is a separate overload, so the
/// default that does nothing runs instead, and Swift reports nothing. It's a warning, because the macro can't resolve
/// a type alias that names the right type.
///
/// The fix-it changes only the parameter, so it's offered only when the parameter is the one difference: removing
/// `async` or `throws` could break the method's body.
private func didUpdatePropsDiagnostic(in memberBlock: MemberBlockSyntax, propsType: String) -> Diagnostic? {
  let methods = memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.filter { method in
    method.name.text == "didUpdateProps"
      && !method.modifiers.contains { [.keyword(.static), .keyword(.class)].contains($0.name.tokenKind) }
  }
  guard let method = methods.first,
    !methods.contains(where: { hasDidUpdatePropsShape($0) && hasDidUpdatePropsParameter($0, propsType: propsType) })
  else {
    return nil
  }
  let expectedType = "\(propsType).Diff"
  var fixIts: [FixIt] = []
  let parameters = method.signature.parameterClause.parameters
  if hasDidUpdatePropsShape(method), parameters.count == 1, let parameter = parameters.first {
    let trailingTrivia =
      parameter.defaultValue?.trailingTrivia ?? parameter.ellipsis?.trailingTrivia ?? parameter.type.trailingTrivia
    let newType = TypeSyntax(stringLiteral: expectedType)
      .with(\.leadingTrivia, parameter.type.leadingTrivia)
      .with(\.trailingTrivia, trailingTrivia)
    let newParameter: FunctionParameterSyntax
    let fixItDescription: String
    if (parameter.secondName ?? parameter.firstName).tokenKind == .wildcard {
      newParameter =
        parameter
        .with(\.firstName, .wildcardToken(leadingTrivia: parameter.firstName.leadingTrivia))
        .with(\.secondName, nil)
        .with(\.type, newType)
        .with(\.ellipsis, nil)
        .with(\.defaultValue, nil)
      fixItDescription = "_: \(expectedType)"
    } else {
      let parameterName = parameter.secondName ?? parameter.firstName
      newParameter =
        parameter
        .with(\.firstName, .wildcardToken(leadingTrivia: parameter.firstName.leadingTrivia, trailingTrivia: .space))
        .with(\.secondName, parameterName.with(\.leadingTrivia, []).with(\.trailingTrivia, []))
        .with(\.type, newType)
        .with(\.ellipsis, nil)
        .with(\.defaultValue, nil)
      fixItDescription = "_ \(parameterName.text): \(expectedType)"
    }
    fixIts.append(
      FixIt(
        message: ExpoViewFixItMessage(
          "Change the parameter to '\(fixItDescription)'",
          id: "expoview-fix-did-update-props"
        ),
        changes: [.replace(oldNode: Syntax(parameter), newNode: Syntax(newParameter))]
      )
    )
  }
  return Diagnostic(
    node: method.name,
    message: ExpoViewDiagnosticMessage(
      "'didUpdateProps' never runs, because it doesn't match the method that core calls: 'func didUpdateProps(_ diff: \(expectedType))', which isn't 'async', doesn't throw and returns nothing. Change the method to match it",
      id: "expoview-did-update-props-signature",
      severity: .warning
    ),
    fixIts: fixIts
  )
}

/// Whether the method has the shape of the `AnyNativeUIKitView` requirement apart from its parameters: it isn't
/// `async`, doesn't throw, has no generic parameters and returns nothing.
private func hasDidUpdatePropsShape(_ method: FunctionDeclSyntax) -> Bool {
  let effects = method.signature.effectSpecifiers
  guard effects?.asyncSpecifier == nil,
    ThrowingKind(effects?.throwsClause) == .none,
    method.genericParameterClause == nil
  else {
    return false
  }
  guard let returnType = method.signature.returnClause?.type else {
    return true
  }
  return isVoidTypeSyntax(returnType)
}

/// Whether the method has the parameter of the `AnyNativeUIKitView` requirement: one unlabeled,
/// non-variadic parameter whose type is the diff of the props type, in one of the spellings that name
/// it without a type alias.
private func hasDidUpdatePropsParameter(_ method: FunctionDeclSyntax, propsType: String) -> Bool {
  let parameters = method.signature.parameterClause.parameters
  guard parameters.count == 1, let parameter = parameters.first,
    parameter.firstName.tokenKind == .wildcard,
    parameter.ellipsis == nil
  else {
    return false
  }
  let props = propsType.filter { !$0.isWhitespace }
  let diffTypes: Set<String> = [
    "\(props).Diff", "Props.Diff", "Self.Props.Diff",
    "PropsDiff<\(props)>", "PropsDiff<Props>", "PropsDiff<Self.Props>",
    "ExpoModulesCore.PropsDiff<\(props)>", "ExpoModulesCore.PropsDiff<Props>",
    "ExpoModulesCore.PropsDiff<Self.Props>",
  ]
  return diffTypes.contains(parameter.type.trimmedDescription.filter { !$0.isWhitespace })
}

/// Reports a non-literal view name argument on `@ExpoView<Props>(...)`, such as a variable, constant,
/// or interpolated string. Absent arguments, `nil`, `.none`, and plain string literals are accepted.
private func diagnoseNameArgument(of node: AttributeSyntax, in context: some MacroExpansionContext) {
  guard let args = node.arguments?.as(LabeledExprListSyntax.self),
    let first = args.first,
    first.label == nil
  else {
    return
  }
  let expression = first.expression
  if expression.is(NilLiteralExprSyntax.self) {
    return
  }
  if let member = expression.as(MemberAccessExprSyntax.self),
    member.base == nil && member.declName.baseName.text == "none"
  {
    return
  }
  if let literal = expression.as(StringLiteralExprSyntax.self), literalContent(of: literal) != nil {
    return
  }
  context.diagnose(
    Diagnostic(
      node: expression,
      message: ExpoViewDiagnosticMessage(
        "@ExpoView name must be a string literal without interpolation: the macro reads the view name from the source, so it can't be a variable, a constant or an interpolated string",
        id: "expoview-name-literal"
      )
    )
  )
}

// MARK: - SwiftUI views

/// The members of a SwiftUI view struct: the `Props` typealias (and `StateType` with `@ObservedObject var state`
/// when a second generic argument is given), the `props` and `children` constants, the weak `appContext`
/// property, the initializer that core calls with them, and the `_jsName` override.
private func swiftUIViewMembers(
  of node: AttributeSyntax,
  structDecl: StructDeclSyntax,
  in context: some MacroExpansionContext
) throws -> [DeclSyntax] {
  guard conformsToSwiftUIView(structDecl) else {
    throw DiagnosticsError(diagnostics: [missingViewConformanceDiagnostic(for: structDecl)])
  }
  // Like a generic class, a generic struct can't be listed in `@ExpoModule(views:)`.
  if structDecl.genericParameterClause != nil {
    throw MacroExpansionErrorMessage(
      "@ExpoView does not support generic structs: a view registered with @ExpoModule(views:) must be concrete"
    )
  }
  guard let genericArgs = genericArguments(of: node) else {
    throw MacroExpansionErrorMessage(
      "@ExpoView requires its props type as a generic argument, as in `@ExpoView<MyViewProps>`"
    )
  }
  let propsType = genericArgs.props
  let stateType = genericArgs.state
  if let existing = existingTypeMemberKind(named: "Props", in: structDecl.memberBlock) {
    throw MacroExpansionErrorMessage(
      "@ExpoView synthesizes a `Props` typealias, but this struct already declares a \(existing) named 'Props'. Rename it"
    )
  }
  if let existing = existingTypeMemberKind(named: "StateType", in: structDecl.memberBlock) {
    if stateType != nil {
      throw MacroExpansionErrorMessage(
        "@ExpoView synthesizes a `StateType` typealias, but this struct already declares a \(existing) named 'StateType'. Rename it"
      )
    }
    throw MacroExpansionErrorMessage(
      "AnyNativeSwiftUIView reserves the `StateType` associated type, but this struct already declares a \(existing) named 'StateType'. Rename it"
    )
  }
  if let existing = existingSynthesizedSwiftUIMember(in: structDecl.memberBlock, hasState: stateType != nil) {
    throw MacroExpansionErrorMessage(
      "@ExpoView synthesizes `\(existing)` for a SwiftUI view, but this struct already declares it. Remove or rename it"
    )
  }

  diagnoseNameArgument(of: node, in: context)

  var members: [DeclSyntax]
  if let stateType {
    members = [
      "public typealias Props = \(raw: propsType)",
      "public typealias StateType = \(raw: stateType)",
      "public let props: Props",
      "@ObservedObject public var state: StateType",
      "public let children: ExpoSwiftUI.Children",
      "public weak let appContext: AppContext?",
      """
      public init(props: Props, state: StateType, children: ExpoSwiftUI.Children, appContext: AppContext? = nil) {
        self.props = props
        self.state = state
        self.children = children
        self.appContext = appContext
      }
      """,
    ]
  } else {
    members = [
      "public typealias Props = \(raw: propsType)",
      "public let props: Props",
      "public let children: ExpoSwiftUI.Children",
      "public weak let appContext: AppContext?",
      """
      public init(props: Props, children: ExpoSwiftUI.Children, appContext: AppContext? = nil) {
        self.props = props
        self.children = children
        self.appContext = appContext
      }
      """,
    ]
  }
  if let jsName = jsNameArgument(of: node) {
    members.append("public nonisolated static let _jsName = \"\(raw: jsName)\"")
  }
  return members
}

/// Whether the struct is a SwiftUI view that the member macro accepts, so the extension macro conforms it.
private func isValidSwiftUIView(_ structDecl: StructDeclSyntax, hasState: Bool) -> Bool {
  return conformsToSwiftUIView(structDecl)
    && structDecl.genericParameterClause == nil
    && existingTypeMemberKind(named: "Props", in: structDecl.memberBlock) == nil
    && existingTypeMemberKind(named: "StateType", in: structDecl.memberBlock) == nil
    && existingSynthesizedSwiftUIMember(in: structDecl.memberBlock, hasState: hasState) == nil
}

/// Whether the struct names `View` or `SwiftUI.View` in its inheritance clause (including behind
/// attributes such as `@preconcurrency View` or compositions such as `View & Sendable`). A macro
/// can't resolve names, so a conformance through another protocol or an extension isn't seen.
private func conformsToSwiftUIView(_ structDecl: StructDeclSyntax) -> Bool {
  return inheritsProtocol(named: "View", in: structDecl)
}

/// The name of a member that the struct form synthesizes and the struct already declares: an instance
/// `props`, `children` or `appContext` property (and `state` when the attribute takes a state type),
/// or an initializer with the synthesized labels (`props:children:appContext:` or
/// `props:state:children:appContext:`). `nil` when there is none. `static` properties and initializers
/// with other labels, such as `props:children:`, don't collide, so the struct can declare them.
private func existingSynthesizedSwiftUIMember(in memberBlock: MemberBlockSyntax, hasState: Bool) -> String? {
  let propertyNames: Set<String> =
    hasState ? ["props", "state", "children", "appContext"] : ["props", "children", "appContext"]
  let initLabels = hasState ? ["props", "state", "children", "appContext"] : ["props", "children", "appContext"]
  let initName = hasState ? "init(props:state:children:appContext:)" : "init(props:children:appContext:)"
  for member in memberBlock.members {
    if let variable = member.decl.as(VariableDeclSyntax.self), !isTypeLevel(variable.modifiers) {
      for binding in variable.bindings {
        if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
          propertyNames.contains(withoutBackticks(name))
        {
          return withoutBackticks(name)
        }
      }
    }
    if let initializer = member.decl.as(InitializerDeclSyntax.self) {
      let labels = initializer.signature.parameterClause.parameters.map { parameter -> String in
        parameter.firstName.tokenKind == .wildcard ? "_" : withoutBackticks(parameter.firstName.text)
      }
      if labels == initLabels {
        return initName
      }
    }
  }
  return nil
}

/// The error for a struct that doesn't name `View` in its inheritance clause, carrying a fix-it that adds it. A struct
/// has no superclass, so the conformance can always go at the end of the clause.
private func missingViewConformanceDiagnostic(for structDecl: StructDeclSyntax) -> Diagnostic {
  let message = ExpoViewDiagnosticMessage(
    "@ExpoView struct must be a SwiftUI view. Add `: View` to the struct declaration",
    id: "expoview-missing-view-conformance"
  )
  let viewType = InheritedTypeSyntax(type: TypeSyntax(IdentifierTypeSyntax(name: .identifier("View"))))
  let fixIt: FixIt
  if let clause = structDecl.inheritanceClause {
    var inherited = clause.inheritedTypes
    if var last = inherited.last {
      // The trivia after the last entry, such as the space before `{`, moves to the new last entry.
      let trailingTrivia = last.trailingTrivia
      last = last.with(\.trailingTrivia, []).with(\.trailingComma, .commaToken(trailingTrivia: .space))
      inherited = InheritedTypeListSyntax(
        Array(inherited.dropLast()) + [last, viewType.with(\.trailingTrivia, trailingTrivia)]
      )
    }
    fixIt = FixIt(
      message: ExpoViewFixItMessage("Conform to 'View'", id: "expoview-add-view-conformance"),
      changes: [.replace(oldNode: Syntax(clause), newNode: Syntax(clause.with(\.inheritedTypes, inherited)))]
    )
  } else {
    let clause = InheritanceClauseSyntax(
      colon: .colonToken(trailingTrivia: .space),
      inheritedTypes: InheritedTypeListSyntax([viewType])
    )
    fixIt = FixIt(
      message: ExpoViewFixItMessage("Conform to 'View'", id: "expoview-add-view-conformance"),
      changes: [
        .replace(
          oldNode: Syntax(structDecl),
          newNode: Syntax(insertingInheritanceClause(clause, into: structDecl))
        )
      ]
    )
  }
  return Diagnostic(node: structDecl.name, message: message, fixIts: [fixIt])
}

// MARK: - Diagnostics

/// The error for a class that doesn't name `ExpoNativeView` in its inheritance clause, carrying a fix-it
/// that adds it.
///
/// The fix-it only applies where the edit is unambiguous. With no inheritance clause at all it
/// inserts `: ExpoNativeView`; with an existing clause it prepends `ExpoNativeView` as the first entry, since
/// Swift requires the superclass to come before any protocol. A class that already names some other
/// superclass gets the diagnostic without a fix-it: replacing that superclass is a decision the macro
/// can't make (see the indirect-inheritance note on `expoViewBaseClassNames`).
private func missingBaseClassDiagnostic(for classDecl: ClassDeclSyntax) -> Diagnostic {
  let message = ExpoViewDiagnosticMessage(
    "@ExpoView class must inherit from ExpoNativeView. Add `: ExpoNativeView` to the class declaration",
    id: "expoview-missing-base-class"
  )
  var fixIts: [FixIt] = []

  if classDecl.inheritanceClause == nil {
    // `class CardView {` -> `class CardView: ExpoNativeView {`, and `class Box<T> {` -> `class Box<T>: ExpoNativeView {`.
    let clause = InheritanceClauseSyntax(
      colon: .colonToken(trailingTrivia: .space),
      inheritedTypes: InheritedTypeListSyntax([
        InheritedTypeSyntax(type: TypeSyntax(IdentifierTypeSyntax(name: .identifier("ExpoNativeView"))))
      ])
    )
    fixIts.append(
      FixIt(
        message: ExpoViewFixItMessage("Inherit from 'ExpoNativeView'", id: "expoview-add-base-class"),
        changes: [
          .replace(
            oldNode: Syntax(classDecl),
            newNode: Syntax(insertingInheritanceClause(clause, into: classDecl))
          )
        ]
      )
    )
  } else if let clause = classDecl.inheritanceClause, inheritsOnlyProtocolsByConvention(clause) {
    // `class CardView: Identifiable {` → `class CardView: ExpoNativeView, Identifiable {`.
    var inherited = clause.inheritedTypes
    if var first = inherited.first {
      first.trailingComma = .commaToken(trailingTrivia: .space)
      first.type = TypeSyntax(IdentifierTypeSyntax(name: .identifier("ExpoNativeView")))
      inherited.insert(first, at: inherited.startIndex)
    }
    fixIts.append(
      FixIt(
        message: ExpoViewFixItMessage("Inherit from 'ExpoNativeView'", id: "expoview-add-base-class"),
        changes: [
          .replace(
            oldNode: Syntax(clause),
            newNode: Syntax(clause.with(\.inheritedTypes, inherited))
          )
        ]
      )
    )
  }

  return Diagnostic(node: classDecl.name, message: message, fixIts: fixIts)
}

/// Whether every entry in the clause looks like a protocol rather than a superclass, by the
/// capitalization-free heuristic that a Swift superclass must come first: if the first entry is one
/// the macro would be replacing, prepending `ExpoNativeView` would produce two superclasses. A macro can't
/// resolve names, so this only reports true when the clause is empty of anything that could be a
/// base class the author chose deliberately. Conservative by design: a wrong guess here would emit a
/// fix-it that doesn't compile.
private func inheritsOnlyProtocolsByConvention(_ clause: InheritanceClauseSyntax) -> Bool {
  // Any entry at all could be a superclass, so only offer the prepend when the author wrote
  // something that is definitely not one: a known protocol-shaped name from the standard library.
  let knownProtocols: Set<String> = [
    "Identifiable", "Equatable", "Hashable", "Codable", "Encodable", "Decodable",
    "Sendable", "CustomStringConvertible", "ObservableObject",
  ]
  return clause.inheritedTypes.allSatisfy { entry in
    guard let name = baseIdentifier(of: entry.type) else {
      return false
    }
    return knownProtocols.contains(name)
  }
}

private struct ExpoViewDiagnosticMessage: ExpoDiagnosticMessage {
  let message: String
  let id: String
  let severity: DiagnosticSeverity

  init(_ message: String, id: String, severity: DiagnosticSeverity = .error) {
    self.message = message
    self.id = id
    self.severity = severity
  }
}

private struct ExpoViewFixItMessage: FixItMessage {
  let message: String
  let fixItID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.fixItID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}

/// Describes an existing type member with `name` on the type, for the collision diagnostic, or `nil`
/// when the name is free. Covers the shapes that would clash with a synthesized typealias (`Props` or
/// `StateType`): another typealias, and a nested type of any kind.
private func existingTypeMemberKind(named name: String, in memberBlock: MemberBlockSyntax) -> String? {
  for member in memberBlock.members {
    let decl = member.decl
    if let typealiasDecl = decl.as(TypeAliasDeclSyntax.self), withoutBackticks(typealiasDecl.name.text) == name {
      return "typealias"
    }
    if let structDecl = decl.as(StructDeclSyntax.self), withoutBackticks(structDecl.name.text) == name {
      return "struct"
    }
    if let nestedClass = decl.as(ClassDeclSyntax.self), withoutBackticks(nestedClass.name.text) == name {
      return "class"
    }
    if let enumDecl = decl.as(EnumDeclSyntax.self), withoutBackticks(enumDecl.name.text) == name {
      return "enum"
    }
    if let actorDecl = decl.as(ActorDeclSyntax.self), withoutBackticks(actorDecl.name.text) == name {
      return "actor"
    }
  }
  return nil
}

/// Base classes an `@ExpoView` may inherit from. The check is syntactic, matching the name in the
/// class's own inheritance clause: both `: ExpoNativeView` and a qualified `: ExpoModulesCore.ExpoNativeView`
/// pass, since `baseIdentifier` reads the trailing name.
///
/// Indirect inheritance does not: a view whose superclass is itself an `ExpoNativeView` subclass
/// (`class Base: ExpoNativeView` then `class CardView: Base`) is rejected, because a macro can't resolve
/// the superclass to check. `@SharedObject` has the same limitation, through the same helper. The
/// workaround is to apply `@ExpoView` to the class that names `ExpoNativeView` directly.
private let expoViewBaseClassNames: Set<String> = ["ExpoNativeView"]

/// The attribute's generic arguments: `props` (`@ExpoView<CardProps>` -> `("CardProps", nil)`) and the
/// optional `state` (`@ExpoView<CardProps, CardState>` -> `("CardProps", "CardState")`), or `nil` when
/// the attribute carries no generic argument clause.
///
/// Both bare (`@ExpoView<...>`) and module-qualified (`@ExpoModulesCore.ExpoView<...>`) forms are read.
private func genericArguments(of attribute: AttributeSyntax) -> (props: String, state: String?)? {
  let arguments: GenericArgumentListSyntax?
  if let identifier = attribute.attributeName.as(IdentifierTypeSyntax.self) {
    arguments = identifier.genericArgumentClause?.arguments
  } else if let member = attribute.attributeName.as(MemberTypeSyntax.self) {
    arguments = member.genericArgumentClause?.arguments
  } else {
    arguments = nil
  }
  guard let arguments else {
    return nil
  }
  var iterator = arguments.makeIterator()
  guard let first = iterator.next(), case .type(let propsType) = first.argument else {
    return nil
  }
  let stateType: String?
  if let second = iterator.next(), case .type(let type) = second.argument {
    stateType = type.trimmedDescription
  } else {
    stateType = nil
  }
  return (props: propsType.trimmedDescription, state: stateType)
}

/// The core protocol that `@ExpoView` conforms a class to. Core registers the view, decodes its props and applies
/// them through it.
private let uiKitViewProtocolName = "AnyNativeUIKitView"

/// The core protocol that `@ExpoView` conforms a SwiftUI view struct to. Core registers the view, decodes its props
/// and creates the struct with them through it.
private let swiftUIViewProtocolName = "AnyNativeSwiftUIView"
