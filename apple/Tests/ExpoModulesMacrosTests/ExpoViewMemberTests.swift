import ExpoModulesMacrosCore
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let macroSpecs: [String: MacroSpec] = [
  "JS": MacroSpec(type: JSMacro.self),
  "ExpoView": MacroSpec(type: ExpoViewMacro.self, conformances: ["AnyNativeUIKitView", "AnyNativeSwiftUIView"]),
]

private func assertExpansion(
  _ original: String,
  expandedSource expected: String,
  diagnostics: [DiagnosticSpec] = [],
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
    fixedSource: fixedSource,
    indentationWidth: .spaces(2),
    failureHandler: recordIssue,
    fileID: fileID,
    filePath: filePath,
    line: line,
    column: column
  )
}

@Suite("@ExpoView members")
struct ExpoViewMemberTests {
  @Test
  func `A function of a view finds the view on the main actor and returns a promise`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS func play() {}

        @JS("seekTo")
        func seek(to time: Double, animated: Bool = false) async throws -> Bool { true }
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          func play() {}
          func seek(to time: Double, animated: Bool = false) async throws -> Bool { true }

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("play") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _view = try NativeViewReference<PlayerView>.decode(this, in: runtime)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "play", received: arguments.count, required: 0, maximum: 0))
              }
              return { _ in
                try await _view.call { _self in
                  _self.play()
                }
                return .undefined()
              }
            }
            prototype.setProperty("seekTo") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _view = try NativeViewReference<PlayerView>.decode(this, in: runtime)
              guard arguments.count >= 1 && arguments.count <= 2 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "seekTo", received: arguments.count, required: 1, maximum: 2))
              }
              let arg0 = try Double.decode(arguments.borrowedValue(at: 0), in: runtime)
              switch arguments.count {
              case 1:
                return { runtime in
                  let result = try await _view.call { _self in
                    try await _self.seek(to: arg0)
                  }
                  return try await runtime.execute {
                    return try Bool.encode(result, in: runtime)
                  }
                }
              default:
                let arg1 = try Bool.decode(arguments.borrowedValue(at: 1), in: runtime)
                return { runtime in
                  let result = try await _view.call { _self in
                    try await _self.seek(to: arg0, animated: arg1)
                  }
                  return try await runtime.execute {
                    return try Bool.encode(result, in: runtime)
                  }
                }
              }
            }
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """
    )
  }

  @Test
  func `A view function that returns Never is called like one that returns nothing`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS func abort() -> Never { fatalError() }
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          func abort() -> Never { fatalError() }

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("abort") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _view = try NativeViewReference<PlayerView>.decode(this, in: runtime)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "abort", received: arguments.count, required: 0, maximum: 0))
              }
              return { _ in
                try await _view.call { (_self) -> Void in
                  _self.abort()
                }
                return .undefined()
              }
            }
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """
    )
  }

  @Test
  func `The arguments and the result of a view function are asserted Sendable`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS func load(_ source: Source) -> Status { .idle }
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          func load(_ source: Source) -> Status { .idle }

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("load") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _view = try NativeViewReference<PlayerView>.decode(this, in: runtime)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "load", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try Source.decode(arguments.borrowedValue(at: 0), in: runtime)
              return { runtime in
                let result = try await _view.call { _self in
                  _self.load(arg0)
                }
                return try await runtime.execute {
                  return try Status.encode(result, in: runtime)
                }
              }
            }
          }

          private func _assertTypesConformance() {
            func load(_: (some JavaScriptDecodable & Sendable & ~Copyable).Type, returning _: (some JavaScriptEncodable & Sendable & ~Copyable).Type) {
            }
            load(Source.self, returning: Status.self)
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """
    )
  }

  @Test
  func `A view without @JS functions gets no function members`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        func play() {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          func play() {}

          public typealias Props = PlayerProps
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """
    )
  }

  @Test
  func `Members that a view can't bind are reported and left out`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS var isPlaying: Bool { false }
        @JS static func create() {}
        @JS(.concurrent) func load() async {}
        @JS(.withAsync("stopAsync")) func stop() {}
        @JS func attach(in runtime: borrowing JavaScriptRuntime) {}
        @JS func snapshot() -> JavaScriptObject {}
        @JS func observe(_ onChange: @escaping (Int) -> Void) {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          var isPlaying: Bool { false }
          static func create() {}
          func load() async {}
          func stop() {}
          func attach(in runtime: borrowing JavaScriptRuntime) {}
          func snapshot() -> JavaScriptObject {}
          func observe(_ onChange: @escaping (Int) -> Void) {}

          public typealias Props = PlayerProps
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS property of a view isn't bound to JavaScript: JavaScript reads a property synchronously, and the view is available only on the main thread. Use a @JS function, which returns a promise",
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
            "'.concurrent' doesn't apply to a function of a view: the function runs on the main actor, where the view is. Remove '.concurrent'",
          line: 5,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "'.withAsync' doesn't apply to a function of a view: every function of a view returns a promise to JavaScript. Remove '.withAsync'",
          line: 6,
          column: 3,
          fixIts: [FixItSpec(message: "Remove '.withAsync'")]
        ),
        DiagnosticSpec(
          message:
            "A function of a view can't take the JavaScript runtime: the function runs on the main actor, and the runtime can be used only on the JavaScript thread. Remove the parameter",
          line: 7,
          column: 31
        ),
        DiagnosticSpec(
          message:
            "A function of a view can't return a 'JavaScriptObject': the function runs on the main actor, and a JavaScript value is valid only on the JavaScript thread. Return a native type that encodes to JavaScript, such as a @Record",
          line: 8,
          column: 26
        ),
        DiagnosticSpec(
          message:
            "The closure 'onChange' of a function of a view must be '@Sendable': the binding creates it on the JavaScript thread, and the function runs on the main actor. Mark its type '@Sendable'",
          line: 9,
          column: 32
        ),
      ]
    )
  }

  @Test
  func `A function isolated to another global actor than the main actor is reported and left out`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS @JavaScriptActor func onJSThread() {}
        @JS @MainActor func onMain() {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          @JavaScriptActor func onJSThread() {}
          @MainActor func onMain() {}

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("onMain") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _view = try NativeViewReference<PlayerView>.decode(this, in: runtime)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "onMain", received: arguments.count, required: 0, maximum: 0))
              }
              return { _ in
                try await _view.call { _self in
                  _self.onMain()
                }
                return .undefined()
              }
            }
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A function of a view runs on the main actor, where the view is, so it can't be isolated to '@JavaScriptActor'. Remove '@JavaScriptActor', or move the function to the module",
          line: 3,
          column: 7,
          fixIts: [FixItSpec(message: "Remove '@JavaScriptActor'")]
        )
      ],
      fixedSource: """
        @ExpoView<PlayerProps>
        final class PlayerView: ExpoNativeView {
          @JS func onJSThread() {}
          @JS @MainActor func onMain() {}
        }
        """
    )
  }

  @Test
  func `A use of #script in a view is reported, and its function is left out`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS func title() -> String {
          #script("return 'Player';")
        }

        func describe() -> String {
          #script("return this.title();")
        }
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          func title() -> String {
            #script("return 'Player';")
          }

          func describe() -> String {
            #script("return this.title();")
          }

          public typealias Props = PlayerProps
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [(4, 5), (8, 5)].map { position in
        DiagnosticSpec(
          message:
            "#script works only in a @JS member of an @ExpoModule, @SharedObject or @JSClass class: @ExpoView doesn't bind members written in JavaScript. Write the member in Swift",
          line: position.0,
          column: position.1
        )
      }
    )
  }

  @Test
  func `An initializer of a view is reported`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS init(name: String) {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          init(name: String) {}

          public typealias Props = PlayerProps
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@JS on an initializer of a view isn't bound to JavaScript: React creates the view when it mounts the component, so JavaScript doesn't construct it. Remove @JS",
          line: 3,
          column: 3
        )
      ]
    )
  }

  @Test
  func `A function named constructor is reported, since the functions become a prototype`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS("constructor") func make() {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          func make() {}

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("constructor") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _view = try NativeViewReference<PlayerView>.decode(this, in: runtime)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "constructor", received: arguments.count, required: 0, maximum: 0))
              }
              return { _ in
                try await _view.call { _self in
                  _self.make()
                }
                return .undefined()
              }
            }
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "The JavaScript name 'constructor' can't be bound: a member named 'constructor' replaces the prototype's reference to the class. Give the @JS function another name with @JS(\"...\")",
          line: 3,
          column: 27
        )
      ]
    )
  }

  @Test
  func `A @JS member of a SwiftUI view is reported`() {
    assertExpansion(
      """
      @ExpoView<SliderProps>
      struct SliderView: View {
        @JS func reset() {}
        var body: some View { EmptyView() }
      }
      """,
      expandedSource: """
        struct SliderView: View {
          func reset() {}
          var body: some View { EmptyView() }

          public typealias Props = SliderProps

          public let props: Props

          public let children: ExpoSwiftUI.Children

          public weak let appContext: AppContext?

          public init(props: Props, children: ExpoSwiftUI.Children, appContext: AppContext? = nil) {
            self.props = props
            self.children = children
            self.appContext = appContext
          }
        }

        extension SliderView: AnyNativeSwiftUIView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS member of the SwiftUI view 'SliderView' isn't bound to JavaScript: only a UIKit view, an @ExpoView class that inherits from ExpoNativeView, binds its @JS functions. Remove @JS, or use a UIKit view",
          line: 3,
          column: 3
        )
      ]
    )
  }
}
