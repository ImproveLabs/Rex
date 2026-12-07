import ExpoModulesMacrosCore
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let macroSpecs: [String: MacroSpec] = [
  "JS": MacroSpec(type: JSMacro.self),
  "Event": MacroSpec(type: EventMacro.self),
  "script": MacroSpec(type: ScriptMacro.self),
  "ViewState": MacroSpec(type: ViewStateMacro.self),
  "SharedObject": MacroSpec(type: SharedObjectMacro.self, conformances: ["AnySharedObject", "Sendable"]),
  "JSClass": MacroSpec(
    type: JSClassMacro.self,
    conformances: ["AnyJavaScriptClass", "AnySharedObject", "JavaScriptDecodable", "Sendable"]
  ),
  "_MutexStored": MacroSpec(type: MutexStoredMacro.self),
]

private func assertExpansion(
  _ original: String,
  expandedSource expected: String,
  diagnostics: [DiagnosticSpec] = [],
  applyFixIts: [String]? = nil,
  fixedSource: String? = nil,
  fileID: StaticString = #fileID,
  filePath: StaticString = #filePath,
  line: UInt = #line,
  column: UInt = #column
) {
  assertMacroExpansion(
    original,
    expandedSource: expected,
    diagnostics: diagnostics,
    macroSpecs: macroSpecs,
    applyFixIts: applyFixIts,
    fixedSource: fixedSource,
    indentationWidth: .spaces(2),
    failureHandler: recordIssue,
    fileID: fileID,
    filePath: filePath,
    line: line,
    column: column
  )
}

@Suite("@ViewState")
struct ViewStateMacroTests {
  @Test
  func `Binds main-actor functions, JS-thread functions, and synchronous properties`() {
    assertExpansion(
      """
      @ViewState
      public final class TextFieldState: ViewState<TextFieldProps> {
        @JS nonisolated var draft = ""
        @JS @JavaScriptActor var note = ""
        @JS var summary: String { note }
        @JS nonisolated let kind = "text-field"

        @JS func focus() {}
        @JS func setSelection(_ range: Selection) -> Selection { range }
        @JS nonisolated func currentDraft() -> String { draft }
        @JS @JavaScriptActor func describe(in runtime: borrowing JavaScriptRuntime) -> String { note }
      }
      """,
      expandedSource: """
        public final class TextFieldState: ViewState<TextFieldProps> {
          nonisolated var draft {
            @storageRestrictions(initializes: _draft)
            init(initialValue) {
              _draft = _Mutex(initialValue)
            }
            get {
              _draft.withLock {
                $0
              }
            }
            set {
              _draft.withLock {
                $0 = newValue
              }
            }
          }

          private let _draft: _Mutex<String>
          @JavaScriptActor var note = ""
          @JavaScriptActor var summary: String { note }
          nonisolated let kind = "text-field"

          func focus() {}
          func setSelection(_ range: Selection) -> Selection { range }
          nonisolated func currentDraft() -> String { draft }
          @JavaScriptActor func describe(in runtime: borrowing JavaScriptRuntime) -> String { note }

          public nonisolated override class var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public override class func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("focus") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _view = try NativeViewReference<TextFieldState>.decode(this, in: runtime)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "focus", received: arguments.count, required: 0, maximum: 0))
              }
              return { _ in
                try await _view.call { _self in
                  _self.focus()
                }
                return .undefined()
              }
            }
            prototype.setProperty("setSelection") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _view = try NativeViewReference<TextFieldState>.decode(this, in: runtime)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "setSelection", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try Selection.decode(arguments.borrowedValue(at: 0), in: runtime)
              return { runtime in
                let result = try await _view.call { _self in
                  _self.setSelection(arg0)
                }
                return try await runtime.execute {
                  return try Selection.encode(result, in: runtime)
                }
              }
            }
            prototype.setProperty("currentDraft") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try NativeViewReference<TextFieldState>.decode(this, in: runtime).withMountedView {
                $0
              }
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "currentDraft", received: arguments.count, required: 0, maximum: 0))
              }
              let value = _self.currentDraft()
              try String.encode(value, into: result, in: runtime)
            }
            prototype.setProperty("describe") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try NativeViewReference<TextFieldState>.decode(this, in: runtime).withMountedView {
                $0
              }
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "describe", received: arguments.count, required: 0, maximum: 0))
              }
              let value = _self.describe(in: runtime)
              try String.encode(value, into: result, in: runtime)
            }
            let draftDescriptor = runtime.createObject()
            draftDescriptor.setProperty("enumerable", value: true)
            draftDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<TextFieldState>.decode(this, in: runtime).withMountedView { _self in
                _self.draft
              }
              try String.encode(value, into: result, in: runtime)
            }
            draftDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "draft", received: arguments.count, required: 1, maximum: 1))
              }
              let value = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              try NativeViewReference<TextFieldState>.decode(this, in: runtime).withMountedView { _self in
                _self.draft = value
              }
            }
            prototype.defineProperty("draft", descriptor: draftDescriptor)
            let noteDescriptor = runtime.createObject()
            noteDescriptor.setProperty("enumerable", value: true)
            noteDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<TextFieldState>.decode(this, in: runtime).withMountedView { _self in
                _self.note
              }
              try String.encode(value, into: result, in: runtime)
            }
            noteDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "note", received: arguments.count, required: 1, maximum: 1))
              }
              let value = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              try NativeViewReference<TextFieldState>.decode(this, in: runtime).withMountedView { _self in
                _self.note = value
              }
            }
            prototype.defineProperty("note", descriptor: noteDescriptor)
            let summaryDescriptor = runtime.createObject()
            summaryDescriptor.setProperty("enumerable", value: true)
            summaryDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<TextFieldState>.decode(this, in: runtime).withMountedView { _self in
                _self.summary
              }
              try String.encode(value, into: result, in: runtime)
            }
            prototype.defineProperty("summary", descriptor: summaryDescriptor)
            let kindDescriptor = runtime.createObject()
            kindDescriptor.setProperty("enumerable", value: true)
            kindDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<TextFieldState>.decode(this, in: runtime).withMountedView { _self in
                _self.kind
              }
              try String.encode(value, into: result, in: runtime)
            }
            prototype.defineProperty("kind", descriptor: kindDescriptor)
          }

          private func _assertTypesConformance() {
            func setSelection(_: (some JavaScriptDecodable & Sendable & ~Copyable).Type, returning _: (some JavaScriptEncodable & Sendable & ~Copyable).Type) {
            }
            setSelection(Selection.self, returning: Selection.self)
          }
        }
        """
    )
  }

  @Test
  func `Open class emits open override hooks and class without @JS members emits nothing`() {
    assertExpansion(
      """
      @ViewState
      open class OpenFieldState: ViewState<TextFieldProps> {
        @JS public func focus() {}
      }
      """,
      expandedSource: """
        open class OpenFieldState: ViewState<TextFieldProps> {
          public func focus() {}

          open nonisolated override class var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          open override class func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("focus") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _view = try NativeViewReference<OpenFieldState>.decode(this, in: runtime)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "focus", received: arguments.count, required: 0, maximum: 0))
              }
              return { _ in
                try await _view.call { _self in
                  _self.focus()
                }
                return .undefined()
              }
            }
          }
        }
        """
    )

    assertExpansion(
      """
      @ViewState
      final class EmptyState: ViewState<TextFieldProps> {
        var count = 0
      }
      """,
      expandedSource: """
        final class EmptyState: ViewState<TextFieldProps> {
          var count = 0
        }
        """
    )
  }

  @Test
  func `Rejects non-class, missing ViewState superclass, generic class, and conflicting macros`() {
    assertExpansion(
      """
      @ViewState
      struct BadState {}
      """,
      expandedSource: """
        struct BadState {}
        """,
      diagnostics: [
        DiagnosticSpec(message: "@ViewState can only be applied to a class", line: 1, column: 1)
      ]
    )

    assertExpansion(
      """
      @ViewState
      final class MissingBase {}
      """,
      expandedSource: """
        final class MissingBase {}
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@ViewState class 'MissingBase' must inherit from 'ViewState<Props>'. Add ': ViewState<MyViewProps>' to the class declaration",
          line: 2,
          column: 13
        )
      ]
    )

    assertExpansion(
      """
      @ViewState
      final class GenericState<T>: ViewState<TextFieldProps> {}
      """,
      expandedSource: """
        final class GenericState<T>: ViewState<TextFieldProps> {}
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@ViewState does not support generic classes: a view state bound with @ExpoView<Props, State> must be concrete",
          line: 1,
          column: 1
        )
      ]
    )

    assertExpansion(
      """
      @ViewState
      @SharedObject
      final class ConflictingState: ViewState<TextFieldProps> {
        @JS func focus() {}
      }
      """,
      expandedSource: """
        final class ConflictingState: ViewState<TextFieldProps> {
          func focus() {}
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @ViewState class can't also have @SharedObject: @ViewState binds the class's @JS members onto the SwiftUI view ref. Remove @SharedObject",
          line: 2,
          column: 1,
          fixIts: [FixItSpec(message: "Remove '@SharedObject'")]
        )
      ],
      fixedSource: """
        @ViewState
        final class ConflictingState: ViewState<TextFieldProps> {
          @JS func focus() {}
        }
        """
    )
  }

  @Test
  func `Diagnoses invalid view-state members and missing @ViewState`() {
    assertExpansion(
      """
      @ViewState
      final class InvalidMembersState: ViewState<TextFieldProps> {
        @JS init() {}
        @JS static func helper() {}
        @JS var unisolated = 0
        @JS nonisolated var collision = 0
        var _collision = 0
        @JS func scripted() -> Int { #script("return 1;") }
        @Event var onTap: () -> Void
      }
      """,
      expandedSource: """
        final class InvalidMembersState: ViewState<TextFieldProps> {
          init() {}
          static func helper() {}
          var unisolated = 0
          nonisolated var collision = 0
          var _collision = 0
          func scripted() -> Int { fatalError("'scripted()' is implemented in JavaScript") }
          var onTap: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@JS on an initializer of a view isn't bound to JavaScript: React creates the view when it mounts the component, so JavaScript doesn't construct it. Remove @JS",
          line: 3,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "A @JS member of a view can't be 'static' or 'class': JavaScript uses the members of a view on one mounted view. Make it an instance member, or move it to the module",
          line: 4,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "A stored @JS property of a view must be 'nonisolated' or '@JavaScriptActor': JavaScript reads and writes it on the JavaScript thread, and the view uses it on the main thread. Mark it 'nonisolated' to share it with the view through a mutex, or isolate it to '@JavaScriptActor' when only JavaScript uses it",
          line: 5,
          column: 3,
          fixIts: [
            FixItSpec(message: "Mark the property 'nonisolated'"),
            FixItSpec(message: "Isolate the property to '@JavaScriptActor'"),
          ]
        ),
        DiagnosticSpec(
          message:
            "@Event can't be used in a 'ViewState' subclass: declare view events as function-typed properties on the @ViewProps struct instead",
          line: 9,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "@ViewState keeps the value of 'collision' in a mutex named '_collision', but the view state already has a member named '_collision'. Rename the property or that member",
          line: 6,
          column: 23
        ),
        DiagnosticSpec(
          message:
            "#script works only in a @JS member of an @ExpoModule, @SharedObject or @JSClass class: @ViewState doesn't bind members written in JavaScript. Write the member in Swift",
          line: 8,
          column: 32
        ),
      ]
    )

    assertExpansion(
      """
      final class ForgottenMacroState: ViewState<TextFieldProps> {
        @JS func focus() {}
      }
      """,
      expandedSource: """
        final class ForgottenMacroState: ViewState<TextFieldProps> {
          func focus() {}
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS member of 'ForgottenMacroState' isn't bound to JavaScript: add @ViewState to 'ForgottenMacroState' to bind its @JS members onto the SwiftUI view ref",
          line: 2,
          column: 3
        )
      ]
    )
  }
}
