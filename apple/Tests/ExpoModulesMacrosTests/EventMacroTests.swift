import ExpoModulesMacrosCore
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let eventMacroSpecs: [String: MacroSpec] = [
  "Event": MacroSpec(type: EventMacro.self)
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
    macroSpecs: eventMacroSpecs,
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

@Suite("@Event macro")
struct EventMacroTests {
  @Test
  func `Payload event expands to a dispatching getter and a conformance assertion`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onProgress: (ProgressEvent) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onProgress: (ProgressEvent) -> Void {
            get {
              { [weak self] payload in
                self?.emit(event: "progress", payload: payload)
              }
            }
          }

          private func _assertTypesConformance_onProgress() {
            func onProgress(_: (some AnyArgument).Type, _: (some EventEmitter).Type) {
            }
            onProgress(ProgressEvent.self, MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `No-payload event dispatches through the payload-less emit overload`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onReady: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onReady: () -> Void {
            get {
              { [weak self] in
                self?.emit(event: "ready")
              }
            }
          }

          private func _assertTypesConformance_onReady() {
            func onReady(_: (some EventEmitter).Type) {
            }
            onReady(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Name argument overrides the JS event name`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event("progress")
        var onProgress: (ProgressEvent) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onProgress: (ProgressEvent) -> Void {
            get {
              { [weak self] payload in
                self?.emit(event: "progress", payload: payload)
              }
            }
          }

          private func _assertTypesConformance_onProgress() {
            func onProgress(_: (some AnyArgument).Type, _: (some EventEmitter).Type) {
            }
            onProgress(ProgressEvent.self, MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Leading acronym after the on prefix is decapitalized`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onURLChange: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onURLChange: () -> Void {
            get {
              { [weak self] in
                self?.emit(event: "urlChange")
              }
            }
          }

          private func _assertTypesConformance_onURLChange() {
            func onURLChange(_: (some EventEmitter).Type) {
            }
            onURLChange(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Name without the on prefix passes through verbatim`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var online: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var online: () -> Void {
            get {
              { [weak self] in
                self?.emit(event: "online")
              }
            }
          }

          private func _assertTypesConformance_online() {
            func online(_: (some EventEmitter).Type) {
            }
            online(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Primitive payload asserts only the emitter conformance`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onCount: (Int) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onCount: (Int) -> Void {
            get {
              { [weak self] payload in
                self?.emit(event: "count", payload: payload)
              }
            }
          }

          private func _assertTypesConformance_onCount() {
            func onCount(_: (some EventEmitter).Type) {
            }
            onCount(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Payload of nested arrays and String-keyed dictionaries of primitives asserts only the emitter conformance`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onScores: ([String: [Int]]) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onScores: ([String: [Int]]) -> Void {
            get {
              { [weak self] payload in
                self?.emit(event: "scores", payload: payload)
              }
            }
          }

          private func _assertTypesConformance_onScores() {
            func onScores(_: (some EventEmitter).Type) {
            }
            onScores(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Set payload is asserted, because Set is not an AnyArgument`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onTags: (Set<String>) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onTags: (Set<String>) -> Void {
            get {
              { [weak self] payload in
                self?.emit(event: "tags", payload: payload)
              }
            }
          }

          private func _assertTypesConformance_onTags() {
            func onTags(_: (some AnyArgument).Type, _: (some EventEmitter).Type) {
            }
            onTags(Set<String>.self, MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Attributed function type is unwrapped to the underlying event`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onReady: @Sendable () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onReady: @Sendable () -> Void {
            get {
              { [weak self] in
                self?.emit(event: "ready")
              }
            }
          }

          private func _assertTypesConformance_onReady() {
            func onReady(_: (some EventEmitter).Type) {
            }
            onReady(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Module-qualified Swift.Void return is accepted`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onReady: () -> Swift.Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onReady: () -> Swift.Void {
            get {
              { [weak self] in
                self?.emit(event: "ready")
              }
            }
          }

          private func _assertTypesConformance_onReady() {
            func onReady(_: (some EventEmitter).Type) {
            }
            onReady(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Parenthesized Void return is accepted`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onReady: () -> (Void)
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onReady: () -> (Void) {
            get {
              { [weak self] in
                self?.emit(event: "ready")
              }
            }
          }

          private func _assertTypesConformance_onReady() {
            func onReady(_: (some EventEmitter).Type) {
            }
            onReady(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Inline event dispatches through emitInline`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event(.inline)
        var onTick: (TickEvent) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onTick: (TickEvent) -> Void {
            get {
              { [weak self] payload in
                self?.emitInline(event: "tick", payload: payload)
              }
            }
          }

          private func _assertTypesConformance_onTick() {
            func onTick(_: (some JavaScriptEncodable & ~Copyable).Type, _: (some EventEmitter).Type) {
            }
            onTick(TickEvent.self, MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Blocking event spelled with the qualified option dispatches through emitBlocking`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event(EventOptions.blocking)
        var onTick: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onTick: () -> Void {
            get {
              { [weak self] in
                self?.emitBlocking(event: "tick")
              }
            }
          }

          private func _assertTypesConformance_onTick() {
            func onTick(_: (some EventEmitter).Type) {
            }
            onTick(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Blocking event combines with a name override`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event("onTick", .blocking)
        var onTick: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onTick: () -> Void {
            get {
              { [weak self] in
                self?.emitBlocking(event: "onTick")
              }
            }
          }

          private func _assertTypesConformance_onTick() {
            func onTick(_: (some EventEmitter).Type) {
            }
            onTick(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Inline and blocking options together are diagnosed`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event(.inline, .blocking)
        var onTick: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onTick: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event can't be both '.inline' and '.blocking': '.blocking' also runs the listeners inline on the JS thread. Remove one of the options",
          line: 2,
          column: 3,
          fixIts: [FixItSpec(message: "Remove '.blocking'")]
        )
      ],
      fixedSource: """
        class MyModule: Module {
          @Event(.inline)
          var onTick: () -> Void
        }
        """
    )
  }

  @Test
  func `The Fix-It for conflicting options removes the one written last and keeps the name`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event("tick", .blocking, .inline)
        var onTick: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onTick: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event can't be both '.inline' and '.blocking': '.blocking' also runs the listeners inline on the JS thread. Remove one of the options",
          line: 2,
          column: 3,
          fixIts: [FixItSpec(message: "Remove '.inline'")]
        )
      ],
      fixedSource: """
        class MyModule: Module {
          @Event("tick", .blocking)
          var onTick: () -> Void
        }
        """
    )
  }

  @Test
  func `Event declared in an extension asserts the extended type`() {
    assertExpansion(
      """
      extension MyModule {
        @Event
        var onReady: () -> Void
      }
      """,
      expandedSource: """
        extension MyModule {
          var onReady: () -> Void {
            get {
              { [weak self] in
                self?.emit(event: "ready")
              }
            }
          }

          private func _assertTypesConformance_onReady() {
            func onReady(_: (some EventEmitter).Type) {
            }
            onReady(MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Let binding produces a diagnostic with a fix-it replacing it with var`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        let onReady: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          let onReady: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event must be applied to a 'var': it expands into a computed property, which a 'let' cannot be. The synthesized property is read-only anyway",
          line: 3,
          column: 3,
          fixIts: [FixItSpec(message: "Replace 'let' with 'var'")]
        )
      ],
      fixedSource: """
        class MyModule: Module {
          @Event
          var onReady: () -> Void
        }
        """
    )
  }

  @Test
  func `Combining @Event with @JS produces a diagnostic`() {
    assertExpansion(
      """
      class MyModule: Module {
        @JS
        @Event
        var onProgress: (ProgressEvent) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          @JS
          var onProgress: (ProgressEvent) -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event and @JS can't be combined on the same property: an event is exposed to JavaScript on its own. Remove @JS",
          line: 2,
          column: 3,
          fixIts: [FixItSpec(message: "Remove '@JS'")]
        )
      ],
      applyFixIts: ["Remove '@JS'"],
      fixedSource: """
        class MyModule: Module {
          @Event
          var onProgress: (ProgressEvent) -> Void
        }
        """
    )
  }

  @Test
  func `Static property produces a diagnostic`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        static var onReady: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          static var onReady: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event must be an instance property: events are emitted from a module or shared object instance. Remove 'static'",
          line: 3,
          column: 3,
          fixIts: [FixItSpec(message: "Remove 'static'")]
        )
      ],
      applyFixIts: ["Remove 'static'"],
      fixedSource: """
        class MyModule: Module {
          @Event
          var onReady: () -> Void
        }
        """
    )
  }

  @Test
  func `Non-function type produces a diagnostic`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onProgress: String
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onProgress: String
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Event property must declare a function type, such as '(Payload) -> Void' or '() -> Void'",
          line: 2,
          column: 3
        )
      ]
    )
  }

  @Test
  func `Optional function type produces a diagnostic`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onProgress: ((ProgressEvent) -> Void)?
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onProgress: ((ProgressEvent) -> Void)?
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Event property must declare a function type, such as '(Payload) -> Void' or '() -> Void'",
          line: 2,
          column: 3
        )
      ]
    )
  }

  @Test
  func `Non-Void return produces a diagnostic`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onProgress: (ProgressEvent) -> Bool
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onProgress: (ProgressEvent) -> Bool
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Event function type must return 'Void': an event dispatches to JavaScript and has no return value",
          line: 3,
          column: 38,
          fixIts: [FixItSpec(message: "Replace 'Bool' with 'Void'")]
        )
      ],
      applyFixIts: ["Replace 'Bool' with 'Void'"],
      fixedSource: """
        class MyModule: Module {
          @Event
          var onProgress: (ProgressEvent) -> Void
        }
        """
    )
  }

  @Test
  func `Multiple payload parameters produce a diagnostic`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onProgress: (Double, String) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onProgress: (Double, String) -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event function type takes at most one payload parameter. Combine multiple values into a single record",
          line: 2,
          column: 3
        )
      ]
    )
  }

  // swift-syntax rewrites a property whose initializer holds a closure before the macro gets it, so
  // `assertMacroExpansion` applies the fix-it at the wrong offset. `FixTests` applies it with `fix`.
  @Test
  func `Initial value produces a diagnostic`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onReady: () -> Void = {}
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onReady: () -> Void = {}
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event property can't have an initial value: the macro synthesizes the closure. Remove the initial value",
          line: 3,
          column: 27,
          fixIts: [FixItSpec(message: "Remove the initial value")]
        )
      ]
    )
  }

  @Test
  func `The static removal fix-it keeps the other modifiers`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event public static var onReady: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          public static var onReady: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event must be an instance property: events are emitted from a module or shared object instance. Remove 'static'",
          line: 2,
          column: 17,
          fixIts: [FixItSpec(message: "Remove 'static'")]
        )
      ],
      applyFixIts: ["Remove 'static'"],
      fixedSource: """
        class MyModule: Module {
          @Event public var onReady: () -> Void
        }
        """
    )
  }

  @Test
  func `A class property produces a diagnostic with a fix-it that removes class`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        class var onReady: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          class var onReady: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event must be an instance property: events are emitted from a module or shared object instance. Remove 'class'",
          line: 3,
          column: 3,
          fixIts: [FixItSpec(message: "Remove 'class'")]
        )
      ],
      applyFixIts: ["Remove 'class'"],
      fixedSource: """
        class MyModule: Module {
          @Event
          var onReady: () -> Void
        }
        """
    )
  }

  @Test
  func `The @JS removal fix-it keeps @Event on the line of the property`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event @JS var onReady: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          @JS var onReady: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event and @JS can't be combined on the same property: an event is exposed to JavaScript on its own. Remove @JS",
          line: 2,
          column: 10,
          fixIts: [FixItSpec(message: "Remove '@JS'")]
        )
      ],
      applyFixIts: ["Remove '@JS'"],
      fixedSource: """
        class MyModule: Module {
          @Event var onReady: () -> Void
        }
        """
    )
  }

  @Test
  func `The Void fix-it replaces a parenthesized return type`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onProgress: (Double) -> (Int, String)
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onProgress: (Double) -> (Int, String)
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Event function type must return 'Void': an event dispatches to JavaScript and has no return value",
          line: 3,
          column: 31,
          fixIts: [FixItSpec(message: "Replace '(Int, String)' with 'Void'")]
        )
      ],
      applyFixIts: ["Replace '(Int, String)' with 'Void'"],
      fixedSource: """
        class MyModule: Module {
          @Event
          var onProgress: (Double) -> Void
        }
        """
    )
  }

  @Test
  func `An initial value without a type annotation gets no fix-it`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onReady = {}
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onReady = {}
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event property can't have an initial value: the macro synthesizes the closure. Remove the initial value",
          line: 3,
          column: 15
        )
      ]
    )
  }

  @Test
  func `A closure payload produces a diagnostic on the closure type`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onTap: ((Int) -> Void) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onTap: ((Int) -> Void) -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event payload can't hold a closure: the payload is encoded to JavaScript, and a native closure can't be encoded",
          line: 3,
          column: 15
        )
      ]
    )
  }

  @Test
  func `A closure nested in a payload type produces a diagnostic on the closure type`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onChange: ([@Sendable () -> Void]) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onChange: ([@Sendable () -> Void]) -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event payload can't hold a closure: the payload is encoded to JavaScript, and a native closure can't be encoded",
          line: 3,
          column: 29
        )
      ]
    )
  }

  @Test
  func `Tuple payload is emitted with an encode closure and asserts its element types`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onMoved: ((x: Int, y: Point)) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onMoved: ((x: Int, y: Point)) -> Void {
            get {
              { [weak self] payload in
                self?.emit(event: "moved", payload: payload, encode: { value, slot, runtime in
                    try JavaScriptValue.encodeTuple(value as (Int, Point), labels: ["x", "y"], into: slot, in: runtime)
                  })
              }
            }
          }

          private func _assertTypesConformance_onMoved() {
            func onMoved(_: (some JavaScriptEncodable & ~Copyable).Type, _: (some EventEmitter).Type) {
            }
            onMoved(Point.self, MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Ownership specifier on event payload is stripped before conformance assertion`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event(.inline)
        var onValue: (borrowing JavaScriptValue) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onValue: (borrowing JavaScriptValue) -> Void {
            get {
              { [weak self] payload in
                self?.emitInline(event: "value", payload: payload)
              }
            }
          }

          private func _assertTypesConformance_onValue() {
            func onValue(_: (some JavaScriptEncodable & ~Copyable).Type, _: (some EventEmitter).Type) {
            }
            onValue(JavaScriptValue.self, MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `inout, variadic, and async event closures are diagnosed`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onMutate: (inout Int) -> Void
        @Event
        var onMany: (Int...) -> Void
        @Event
        var onAsync: (Int) async -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onMutate: (inout Int) -> Void
          var onMany: (Int...) -> Void
          var onAsync: (Int) async -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event payload can't be 'inout': the payload is encoded and sent to JavaScript, which can't write it back or share its isolation",
          line: 3,
          column: 18
        ),
        DiagnosticSpec(
          message: "@Event payload can't be variadic. Pass an array instead",
          line: 5,
          column: 16
        ),
        DiagnosticSpec(
          message: "@Event function type can't be 'async': an event dispatches synchronously to JavaScript",
          line: 7,
          column: 22
        ),
      ]
    )
  }

  @Test
  func `Free-form Dictionary, Array, and Swift.Any are skipped for scheduled events and asserted for inline events`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event
        var onScheduled: (Dictionary<String, Any>) -> Void
        @Event(.inline)
        var onInline: ([String: Any]) -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onScheduled: (Dictionary<String, Any>) -> Void {
            get {
              { [weak self] payload in
                self?.emit(event: "scheduled", payload: payload)
              }
            }
          }

          private func _assertTypesConformance_onScheduled() {
            func onScheduled(_: (some EventEmitter).Type) {
            }
            onScheduled(MyModule.self)
          }
          var onInline: ([String: Any]) -> Void {
            get {
              { [weak self] payload in
                self?.emitInline(event: "inline", payload: payload)
              }
            }
          }

          private func _assertTypesConformance_onInline() {
            func onInline(_: (some JavaScriptEncodable & ~Copyable).Type, _: (some EventEmitter).Type) {
            }
            onInline([String: Any].self, MyModule.self)
          }
        }
        """
    )
  }

  @Test
  func `Conflicting options fix-it removes all occurrences of the option written last`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event(.inline, .blocking, .inline)
        var onTick: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onTick: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event can't be both '.inline' and '.blocking': '.blocking' also runs the listeners inline on the JS thread. Remove one of the options",
          line: 2,
          column: 3,
          fixIts: [FixItSpec(message: "Remove '.inline'")]
        )
      ],
      fixedSource: """
        class MyModule: Module {
          @Event(.blocking)
          var onTick: () -> Void
        }
        """
    )
  }

  @Test
  func `Non-literal event names and unrelated member access are diagnosed`() {
    assertExpansion(
      """
      class MyModule: Module {
        @Event(eventName)
        var onFirst: () -> Void
        @Event(Constants.inline)
        var onSecond: () -> Void
        @Event(.customName)
        var onThird: () -> Void
      }
      """,
      expandedSource: """
        class MyModule: Module {
          var onFirst: () -> Void
          var onSecond: () -> Void
          var onThird: () -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Event name must be a string literal without interpolation: the macro reads the event name from the source, so it can't be a variable, a constant or an interpolated string",
          line: 2,
          column: 10
        ),
        DiagnosticSpec(
          message:
            "@Event name must be a string literal without interpolation: the macro reads the event name from the source, so it can't be a variable, a constant or an interpolated string",
          line: 4,
          column: 10
        ),
        DiagnosticSpec(
          message:
            "@Event name must be a string literal without interpolation: the macro reads the event name from the source, so it can't be a variable, a constant or an interpolated string",
          line: 6,
          column: 10
        ),
      ]
    )
  }
}
