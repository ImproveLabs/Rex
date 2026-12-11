import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxMacros

/// Member and member-attribute macro applied to a `ViewState<Props>` subclass, binding its `@JS`
/// instance functions and synchronous properties onto the view's JavaScript members object:
///
///   @ViewState
///   final class TextFieldState: ViewState<TextFieldProps> {
///     @Published var isFocused = false
///
///     @JS func focus() {
///       isFocused = true
///     }
///   }
///
///   @ExpoView<TextFieldProps, TextFieldState>
///   struct TextFieldView: View {
///     var body: some View { ... }
///   }
///
/// Reuses the same member binding rules as `@ExpoView` on a UIKit view (`viewMembers` and
/// `viewMemberAttribute`):
/// - `@JS` instance functions run on the main actor by default (returning a promise), or on the
///   JavaScript thread when marked `nonisolated` or `@JavaScriptActor`.
/// - `@JS` instance properties run synchronously on the JavaScript thread (`nonisolated` stored
///   `var`s are automatically wrapped in `@_MutexStored`; computed properties and `let`s get
///   `@JavaScriptActor` unless `nonisolated`).
/// - Both recover the mounted state from `NativeViewRegistry` via `NativeViewReference<Self>`.
///
/// When the class has bindable `@JS` members, the macro overrides `ViewState._hasJSMembers` and
/// `ViewState._decorateView(prototype:in:)`, which `AnyNativeSwiftUIView` delegates to.
public struct ViewStateMacro: MemberMacro, MemberAttributeMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self) else {
      throw MacroExpansionErrorMessage("@ViewState can only be applied to a class")
    }
    if let conflict = conflictingMacroDiagnostic(on: classDecl) {
      throw DiagnosticsError(diagnostics: [conflict])
    }
    guard inheritsFromViewState(classDecl) else {
      throw DiagnosticsError(diagnostics: [missingBaseClassDiagnostic(for: classDecl)])
    }
    if classDecl.genericParameterClause != nil {
      throw MacroExpansionErrorMessage(
        "@ViewState does not support generic classes: a view state bound with @ExpoView<Props, State> must be concrete"
      )
    }
    return viewMembers(
      of: classDecl,
      macroName: "@ViewState",
      viewAttribute: node,
      overridesBase: true,
      in: context
    )
  }

  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingAttributesFor member: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [AttributeSyntax] {
    guard let classDecl = declaration.as(ClassDeclSyntax.self),
      conflictingMacroDiagnostic(on: classDecl) == nil,
      inheritsFromViewState(classDecl),
      classDecl.genericParameterClause == nil,
      let attribute = viewMemberAttribute(for: member, in: classDecl, viewAttribute: node)
    else {
      return []
    }
    return [attribute]
  }
}

private func conflictingMacroDiagnostic(on classDecl: ClassDeclSyntax) -> Diagnostic? {
  let conflicts: [(name: String, id: String, fixItID: String)] = [
    ("SharedObject", "viewstate-with-sharedobject", "viewstate-remove-sharedobject"),
    ("JSClass", "viewstate-with-jsclass", "viewstate-remove-jsclass"),
    ("ExpoView", "viewstate-with-expoview", "viewstate-remove-expoview"),
    ("ExpoModule", "viewstate-with-expomodule", "viewstate-remove-expomodule"),
  ]
  for conflict in conflicts {
    if let attribute = classDecl.attributes.firstAttribute(named: conflict.name) {
      let fixIt = FixIt(
        message: ViewStateFixItMessage("Remove '@\(conflict.name)'", id: conflict.fixItID),
        changes: removalChanges(of: attribute)
      )
      return Diagnostic(
        node: attribute,
        message: ViewStateDiagnosticMessage(
          "A @ViewState class can't also have @\(conflict.name): @ViewState binds the class's @JS members onto the SwiftUI view ref. Remove @\(conflict.name)",
          id: conflict.id
        ),
        fixIts: [fixIt]
      )
    }
  }
  return nil
}

private func missingBaseClassDiagnostic(for classDecl: ClassDeclSyntax) -> Diagnostic {
  return Diagnostic(
    node: classDecl.name,
    message: ViewStateDiagnosticMessage(
      "@ViewState class '\(classDecl.name.text)' must inherit from 'ViewState<Props>'. Add ': ViewState<MyViewProps>' to the class declaration",
      id: "viewstate-missing-base-class"
    )
  )
}

private struct ViewStateDiagnosticMessage: ExpoDiagnosticMessage {
  let message: String
  let id: String
  let severity: DiagnosticSeverity = .error

  init(_ message: String, id: String) {
    self.message = message
    self.id = id
  }
}

private struct ViewStateFixItMessage: FixItMessage {
  let message: String
  let fixItID: MessageID

  init(_ message: String, id: String) {
    self.message = message
    self.fixItID = MessageID(domain: "ExpoModulesMacros", id: id)
  }
}
