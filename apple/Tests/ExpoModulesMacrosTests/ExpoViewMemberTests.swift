import ExpoModulesMacrosCore
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let macroSpecs: [String: MacroSpec] = [
  "JS": MacroSpec(type: JSMacro.self),
  "ExpoView": MacroSpec(type: ExpoViewMacro.self, conformances: ["AnyNativeUIKitView", "AnyNativeSwiftUIView"]),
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
        @JS @MainActor var isPlaying: Bool { false }
        @JS static func create() {}
        @JS(.concurrent) func load() async {}
        @JS(.withAsync("stopAsync")) func stop() {}
        @JS func attach(in runtime: borrowing JavaScriptRuntime) {}
        @JS func snapshot() -> JavaScriptObject {}
        @JS func observe(_ onChange: @escaping (Int) -> Void) {}
        @JS func prepare(in runtime: borrowing JavaScriptRuntime) async {}
        @JS func capture() async -> JavaScriptObject {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          @MainActor var isPlaying: Bool { false }
          static func create() {}
          func load() async {}
          func stop() {}
          func attach(in runtime: borrowing JavaScriptRuntime) {}
          func snapshot() -> JavaScriptObject {}
          func observe(_ onChange: @escaping (Int) -> Void) {}
          func prepare(in runtime: borrowing JavaScriptRuntime) async {}
          func capture() async -> JavaScriptObject {}

          public typealias Props = PlayerProps
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS property of a view can't be isolated to '@MainActor': JavaScript reads and writes it synchronously on the JavaScript thread. Remove '@MainActor', or use a @JS function, which returns a promise",
          line: 3,
          column: 7,
          fixIts: [FixItSpec(message: "Remove '@MainActor'")]
        ),
        DiagnosticSpec(
          message:
            "A @JS member of a view can't be 'static' or 'class': JavaScript uses the members of a view on one mounted view. Make it an instance member, or move it to the module",
          line: 4,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "'.concurrent' doesn't apply to a function of a view: the function runs on the main actor, or on the JavaScript thread when it's 'nonisolated' or '@JavaScriptActor'. Remove '.concurrent'",
          line: 5,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "'.withAsync' doesn't apply to a function of a view: a function of a view returns a promise when it runs on the main actor or is 'async'. Remove '.withAsync'",
          line: 6,
          column: 3,
          fixIts: [FixItSpec(message: "Remove '.withAsync'")]
        ),
        DiagnosticSpec(
          message:
            "A function of a view can't take the JavaScript runtime: the function runs on the main actor, and the runtime can be used only on the JavaScript thread. Remove the parameter, or make the function 'nonisolated' or '@JavaScriptActor' to run it on the JavaScript thread",
          line: 7,
          column: 31
        ),
        DiagnosticSpec(
          message:
            "A function of a view can't return a 'JavaScriptObject': the function runs on the main actor, and a JavaScript value is valid only on the JavaScript thread. Return a native type that encodes to JavaScript, such as a @Record, or make the function 'nonisolated' or '@JavaScriptActor' to run it on the JavaScript thread",
          line: 8,
          column: 26
        ),
        DiagnosticSpec(
          message:
            "The closure 'onChange' of a function of a view must be '@Sendable': the binding creates it on the JavaScript thread, and the function runs on the main actor. Mark its type '@Sendable', or make the function 'nonisolated' or '@JavaScriptActor' to run it on the JavaScript thread",
          line: 9,
          column: 32
        ),
        DiagnosticSpec(
          message:
            "A function of a view can't take the JavaScript runtime: the function runs on the main actor, and the runtime can be used only on the JavaScript thread. Remove the parameter",
          line: 10,
          column: 32
        ),
        DiagnosticSpec(
          message:
            "A function of a view can't return a 'JavaScriptObject': the function runs on the main actor, and a JavaScript value is valid only on the JavaScript thread. Return a native type that encodes to JavaScript, such as a @Record",
          line: 11,
          column: 31
        ),
      ]
    )
  }

  @Test
  func `A function of a view isolated to another global actor is reported and left out`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS @DatabaseActor func save() {}
        @JS @MainActor func onMain() {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          @DatabaseActor func save() {}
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
            "A function of a view runs on the main actor, or on the JavaScript thread when it's 'nonisolated' or '@JavaScriptActor', so it can't be isolated to '@DatabaseActor'. Remove '@DatabaseActor', or move the function to the module",
          line: 3,
          column: 7,
          fixIts: [FixItSpec(message: "Remove '@DatabaseActor'")]
        )
      ],
      fixedSource: """
        @ExpoView<PlayerProps>
        final class PlayerView: ExpoNativeView {
          @JS func save() {}
          @JS @MainActor func onMain() {}
        }
        """
    )
  }

  @Test
  func `A nonisolated or @JavaScriptActor function of a view returns its result on the JavaScript thread`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS nonisolated func currentTime() -> Double { 0 }

        @JS @JavaScriptActor
        func describe(_ value: JavaScriptValue, in runtime: borrowing JavaScriptRuntime) -> String { "" }
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          nonisolated func currentTime() -> Double { 0 }

          @JavaScriptActor
          func describe(_ value: JavaScriptValue, in runtime: borrowing JavaScriptRuntime) -> String { "" }

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("currentTime") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView {
                $0
              }
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "currentTime", received: arguments.count, required: 0, maximum: 0))
              }
              let value = _self.currentTime()
              try Double.encode(value, into: result, in: runtime)
            }
            prototype.setProperty("describe") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView {
                $0
              }
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "describe", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try JavaScriptValue.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value = _self.describe(arg0, in: runtime)
              try String.encode(value, into: result, in: runtime)
            }
          }

          private func _assertTypesConformance() {
            func describe(_: (some JavaScriptDecodable & ~Copyable).Type) {
            }
            describe(JavaScriptValue.self)
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """
    )
  }

  @Test
  func `An async nonisolated or @JavaScriptActor function of a view returns a promise`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS nonisolated func load(_ url: String) async throws -> Bool { true }
        @JS @JavaScriptActor func prepare() async {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          nonisolated func load(_ url: String) async throws -> Bool { true }
          @JavaScriptActor func prepare() async {}

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("load") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _self = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView {
                $0
              }
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "load", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              return { runtime in
                let result = try await _self.load(arg0)
                return try await runtime.execute {
                  return try Bool.encode(result, in: runtime)
                }
              }
            }
            prototype.setProperty("prepare") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _self = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView {
                $0
              }
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "prepare", received: arguments.count, required: 0, maximum: 0))
              }
              return { _ in
                await _self.prepare()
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
  func `Functions on the JavaScript thread that a view can't bind are reported and left out`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS nonisolated func attach(in runtime: borrowing JavaScriptRuntime) async {}
        @JS @JavaScriptActor func snapshot() async -> JavaScriptObject {}
        @JS(.concurrent) nonisolated func load(in runtime: borrowing JavaScriptRuntime) {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          nonisolated func attach(in runtime: borrowing JavaScriptRuntime) async {}
          @JavaScriptActor func snapshot() async -> JavaScriptObject {}
          nonisolated func load(in runtime: borrowing JavaScriptRuntime) {}

          public typealias Props = PlayerProps
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS function can take the JavaScript runtime only when it's synchronous: an 'async' function can resume on another thread after an 'await', and the runtime can be used only on the JavaScript thread. Remove the parameter, or make the function synchronous",
          line: 3,
          column: 43
        ),
        DiagnosticSpec(
          message:
            "An 'async' @JS function can't return a 'JavaScriptObject': an 'async' function can resume on another thread after an 'await', and a JavaScript value is valid only on the JavaScript thread. Return a native type that encodes to JavaScript, such as a @Record or [String: Any], or make the function synchronous",
          line: 4,
          column: 49
        ),
        DiagnosticSpec(
          message:
            "'.concurrent' doesn't apply to a function of a view: the function runs on the main actor, or on the JavaScript thread when it's 'nonisolated' or '@JavaScriptActor'. Remove '.concurrent'",
          line: 5,
          column: 3
        ),
      ]
    )
  }

  @Test
  func `A property of a view binds a synchronous accessor on the JavaScript actor`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS var position: Double {
          positionStore.withLock { $0 }
        }

        @JS("volume") var volumeLevel: Double {
          get { volumeStore.withLock { $0 } }
          set { volumeStore.withLock { $0 = newValue } }
        }

        @JS nonisolated let kind = "player"

        var title = "Player"
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          @JavaScriptActor var position: Double {
            positionStore.withLock { $0 }
          }
          @JavaScriptActor var volumeLevel: Double {
            get { volumeStore.withLock { $0 } }
            set { volumeStore.withLock { $0 = newValue } }
          }

          nonisolated let kind = "player"

          var title = "Player"

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let positionDescriptor = runtime.createObject()
            positionDescriptor.setProperty("enumerable", value: true)
            positionDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.position
              }
              try Double.encode(value, into: result, in: runtime)
            }
            prototype.defineProperty("position", descriptor: positionDescriptor)
            let volumeLevelDescriptor = runtime.createObject()
            volumeLevelDescriptor.setProperty("enumerable", value: true)
            volumeLevelDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.volumeLevel
              }
              try Double.encode(value, into: result, in: runtime)
            }
            volumeLevelDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "volume", received: arguments.count, required: 1, maximum: 1))
              }
              let value = try Double.decode(arguments.borrowedValue(at: 0), in: runtime)
              try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.volumeLevel = value
              }
            }
            prototype.defineProperty("volume", descriptor: volumeLevelDescriptor)
            let kindDescriptor = runtime.createObject()
            kindDescriptor.setProperty("enumerable", value: true)
            kindDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.kind
              }
              try String.encode(value, into: result, in: runtime)
            }
            prototype.defineProperty("kind", descriptor: kindDescriptor)
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """
    )
  }

  @Test
  func `A property of a view isolated to another global actor gets a fix-it that removes the attribute`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS @MainActor var title: String { "" }
        @JS @MainActor public var subtitle: String { "" }
        @JS
        @UIActor
        var label: String { "" }
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          @MainActor var title: String { "" }
          @MainActor public var subtitle: String { "" }
          @UIActor
          var label: String { "" }

          public typealias Props = PlayerProps
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS property of a view can't be isolated to '@MainActor': JavaScript reads and writes it synchronously on the JavaScript thread. Remove '@MainActor', or use a @JS function, which returns a promise",
          line: 3,
          column: 7,
          fixIts: [FixItSpec(message: "Remove '@MainActor'")]
        ),
        DiagnosticSpec(
          message:
            "A @JS property of a view can't be isolated to '@MainActor': JavaScript reads and writes it synchronously on the JavaScript thread. Remove '@MainActor', or use a @JS function, which returns a promise",
          line: 4,
          column: 7,
          fixIts: [FixItSpec(message: "Remove '@MainActor'")]
        ),
        DiagnosticSpec(
          message:
            "A @JS property of a view can't be isolated to '@UIActor': JavaScript reads and writes it synchronously on the JavaScript thread. Remove '@UIActor', or use a @JS function, which returns a promise",
          line: 6,
          column: 3,
          fixIts: [FixItSpec(message: "Remove '@UIActor'")]
        ),
      ],
      fixedSource: """
        @ExpoView<PlayerProps>
        final class PlayerView: ExpoNativeView {
          @JS var title: String { "" }
          @JS public var subtitle: String { "" }
          @JS
          var label: String { "" }
        }
        """
    )
  }

  @Test
  func `A nonisolated stored property of a view keeps its value in a mutex`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS nonisolated var position: Double = 0
        @JS public nonisolated var volume = 1.0
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          nonisolated var position: Double {
            @storageRestrictions(initializes: _position)
            init(initialValue) {
              _position = _Mutex(initialValue)
            }
            get {
              _position.withLock {
                $0
              }
            }
            set {
              _position.withLock {
                $0 = newValue
              }
            }
          }

          private let _position: _Mutex<Double>
          public nonisolated var volume {
            @storageRestrictions(initializes: _volume)
            init(initialValue) {
              _volume = _Mutex(initialValue)
            }
            get {
              _volume.withLock {
                $0
              }
            }
            set {
              _volume.withLock {
                $0 = newValue
              }
            }
          }

          private let _volume: _Mutex<Double>

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let positionDescriptor = runtime.createObject()
            positionDescriptor.setProperty("enumerable", value: true)
            positionDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.position
              }
              try Double.encode(value, into: result, in: runtime)
            }
            positionDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "position", received: arguments.count, required: 1, maximum: 1))
              }
              let value = try Double.decode(arguments.borrowedValue(at: 0), in: runtime)
              try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.position = value
              }
            }
            prototype.defineProperty("position", descriptor: positionDescriptor)
            let volumeDescriptor = runtime.createObject()
            volumeDescriptor.setProperty("enumerable", value: true)
            volumeDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.volume
              }
              try Double.encode(value, into: result, in: runtime)
            }
            volumeDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "volume", received: arguments.count, required: 1, maximum: 1))
              }
              let value = try Double.decode(arguments.borrowedValue(at: 0), in: runtime)
              try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.volume = value
              }
            }
            prototype.defineProperty("volume", descriptor: volumeDescriptor)
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """
    )
  }

  @Test
  func `An implicitly unwrapped property keeps an optional in the mutex`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS nonisolated var label: String! = "Player"
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          nonisolated var label: String! {
            @storageRestrictions(initializes: _label)
            init(initialValue) {
              _label = _Mutex(initialValue)
            }
            get {
              _label.withLock {
                $0
              }
            }
            set {
              _label.withLock {
                $0 = newValue
              }
            }
          }

          private let _label: _Mutex<String?>

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let labelDescriptor = runtime.createObject()
            labelDescriptor.setProperty("enumerable", value: true)
            labelDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.label
              }
              try String?.encode(value, into: result, in: runtime)
            }
            labelDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "label", received: arguments.count, required: 1, maximum: 1))
              }
              let value = try String?.decode(arguments.borrowedValue(at: 0), in: runtime)
              try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.label = value
              }
            }
            prototype.defineProperty("label", descriptor: labelDescriptor)
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """
    )
  }

  @Test
  func `A nonisolated(unsafe) stored property of a view gets a warning with a fix-it that removes (unsafe)`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS nonisolated(unsafe) var rate = 1.0
        @JS nonisolated(unsafe) var level: Double = 0 {
          didSet {}
        }
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          nonisolated(unsafe) var rate = 1.0
          nonisolated(unsafe) var level: Double = 0 {
            didSet {}
          }

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let rateDescriptor = runtime.createObject()
            rateDescriptor.setProperty("enumerable", value: true)
            rateDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.rate
              }
              try Double.encode(value, into: result, in: runtime)
            }
            rateDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "rate", received: arguments.count, required: 1, maximum: 1))
              }
              let value = try Double.decode(arguments.borrowedValue(at: 0), in: runtime)
              try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.rate = value
              }
            }
            prototype.defineProperty("rate", descriptor: rateDescriptor)
            let levelDescriptor = runtime.createObject()
            levelDescriptor.setProperty("enumerable", value: true)
            levelDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.level
              }
              try Double.encode(value, into: result, in: runtime)
            }
            levelDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "level", received: arguments.count, required: 1, maximum: 1))
              }
              let value = try Double.decode(arguments.borrowedValue(at: 0), in: runtime)
              try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.level = value
              }
            }
            prototype.defineProperty("level", descriptor: levelDescriptor)
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A stored @JS property of a view with 'nonisolated(unsafe)' has no lock: JavaScript reads and writes it on the JavaScript thread, and the view uses it on the main thread, so a data race can occur. Remove '(unsafe)', and @ExpoView keeps the value in a mutex",
          line: 3,
          column: 7,
          severity: .warning,
          fixIts: [FixItSpec(message: "Remove '(unsafe)'")]
        )
      ],
      fixedSource: """
        @ExpoView<PlayerProps>
        final class PlayerView: ExpoNativeView {
          @JS nonisolated var rate = 1.0
          @JS nonisolated(unsafe) var level: Double = 0 {
            didSet {}
          }
        }
        """
    )
  }

  @Test
  func `A property whose mutex would take the name of another member is reported and left out`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>("Player")
      final class PlayerView: ExpoNativeView {
        private let _position = 0
        @JS nonisolated var position = 0.0
        @JS nonisolated var hasJSMembers = false
        @JS nonisolated var decorateView = 0
        @JS nonisolated var jsName = ""
        @JS func play() {}
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          private let _position = 0
          nonisolated var position = 0.0
          nonisolated var hasJSMembers = false
          nonisolated var decorateView = 0
          nonisolated var jsName = ""
          func play() {}

          public typealias Props = PlayerProps

          public nonisolated static let _jsName = "Player"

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
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@ExpoView keeps the value of 'position' in a mutex named '_position', but the view already has a member named '_position'. Rename the property or that member",
          line: 4,
          column: 23
        ),
        DiagnosticSpec(
          message:
            "@ExpoView keeps the value of 'hasJSMembers' in a mutex named '_hasJSMembers', but @ExpoView also generates a member named '_hasJSMembers' in the view. Rename the property",
          line: 5,
          column: 23
        ),
        DiagnosticSpec(
          message:
            "@ExpoView keeps the value of 'decorateView' in a mutex named '_decorateView', but @ExpoView also generates a member named '_decorateView' in the view. Rename the property",
          line: 6,
          column: 23
        ),
        DiagnosticSpec(
          message:
            "@ExpoView keeps the value of 'jsName' in a mutex named '_jsName', but @ExpoView also generates a member named '_jsName' in the view. Rename the property",
          line: 7,
          column: 23
        ),
      ]
    )
  }

  @Test
  func `A hand-written storage attribute isn't added again`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS @_MutexStored nonisolated var position: Double = 0
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          nonisolated var position: Double {
            @storageRestrictions(initializes: _position)
            init(initialValue) {
              _position = _Mutex(initialValue)
            }
            get {
              _position.withLock {
                $0
              }
            }
            set {
              _position.withLock {
                $0 = newValue
              }
            }
          }

          private let _position: _Mutex<Double>

          public typealias Props = PlayerProps

          public nonisolated static var _hasJSMembers: Bool {
            true
          }

          @JavaScriptActor
          public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let positionDescriptor = runtime.createObject()
            positionDescriptor.setProperty("enumerable", value: true)
            positionDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.position
              }
              try Double.encode(value, into: result, in: runtime)
            }
            positionDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "position", received: arguments.count, required: 1, maximum: 1))
              }
              let value = try Double.decode(arguments.borrowedValue(at: 0), in: runtime)
              try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
                _self.position = value
              }
            }
            prototype.defineProperty("position", descriptor: positionDescriptor)
          }
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """
    )
  }

  @Test
  func `A stored property of a view without nonisolated or @JavaScriptActor gets a fix-it for each`() {
    let source = """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS var position: Double = 0
        @JS public private(set) var title = "Player"
        @JS
        var volume = 1.0 {
          didSet {}
        }
        @JS @JavaScriptActor var count = 0
      }
      """
    let message =
      "A stored @JS property of a view must be 'nonisolated' or '@JavaScriptActor': JavaScript reads and writes it on the JavaScript thread, and the view uses it on the main thread. Mark it 'nonisolated' to share it with the view through a mutex, or isolate it to '@JavaScriptActor' when only JavaScript uses it"
    let diagnostics = [
      DiagnosticSpec(
        message: message,
        line: 3,
        column: 3,
        fixIts: [
          FixItSpec(message: "Mark the property 'nonisolated'"),
          FixItSpec(message: "Isolate the property to '@JavaScriptActor'"),
        ]
      ),
      DiagnosticSpec(
        message: message,
        line: 4,
        column: 3,
        fixIts: [
          FixItSpec(message: "Mark the property 'nonisolated'"),
          FixItSpec(message: "Isolate the property to '@JavaScriptActor'"),
        ]
      ),
      DiagnosticSpec(
        message: message,
        line: 5,
        column: 3,
        fixIts: [FixItSpec(message: "Isolate the property to '@JavaScriptActor'")]
      ),
    ]
    let expandedSource = """
      final class PlayerView: ExpoNativeView {
        var position: Double = 0
        public private(set) var title = "Player"
        var volume = 1.0 {
          didSet {}
        }
        @JavaScriptActor var count = 0

        public typealias Props = PlayerProps

        public nonisolated static var _hasJSMembers: Bool {
          true
        }

        @JavaScriptActor
        public static func _decorateView(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          let countDescriptor = runtime.createObject()
          countDescriptor.setProperty("enumerable", value: true)
          countDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
            let value = try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
              _self.count
            }
            try Int.encode(value, into: result, in: runtime)
          }
          countDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
            guard arguments.count >= 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "count", received: arguments.count, required: 1, maximum: 1))
            }
            let value = try Int.decode(arguments.borrowedValue(at: 0), in: runtime)
            try NativeViewReference<PlayerView>.decode(this, in: runtime).withMountedView { _self in
              _self.count = value
            }
          }
          prototype.defineProperty("count", descriptor: countDescriptor)
        }
      }

      extension PlayerView: AnyNativeUIKitView {
      }
      """
    assertExpansion(
      source,
      expandedSource: expandedSource,
      diagnostics: diagnostics,
      applyFixIts: ["Mark the property 'nonisolated'"],
      fixedSource: """
        @ExpoView<PlayerProps>
        final class PlayerView: ExpoNativeView {
          @JS nonisolated var position: Double = 0
          @JS public private(set) nonisolated var title = "Player"
          @JS
          var volume = 1.0 {
            didSet {}
          }
          @JS @JavaScriptActor var count = 0
        }
        """
    )
    assertExpansion(
      source,
      expandedSource: expandedSource,
      diagnostics: diagnostics,
      applyFixIts: ["Isolate the property to '@JavaScriptActor'"],
      fixedSource: """
        @ExpoView<PlayerProps>
        final class PlayerView: ExpoNativeView {
          @JS @JavaScriptActor var position: Double = 0
          @JS @JavaScriptActor public private(set) var title = "Player"
          @JS
          @JavaScriptActor var volume = 1.0 {
            didSet {}
          }
          @JS @JavaScriptActor var count = 0
        }
        """
    )
  }

  @Test
  func `A nonisolated stored property of a view that the mutex can't keep is reported and left out`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS nonisolated var (x, y) = (0.0, 0.0)
        @JS nonisolated var level: Double = 0 {
          didSet {}
        }
        @JS nonisolated var date = Date()
        @JS nonisolated weak var delegate: PlayerDelegate?
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          nonisolated var (x, y) = (0.0, 0.0)
          nonisolated var level: Double = 0 {
            didSet {}
          }
          nonisolated var date = Date()
          nonisolated weak var delegate: PlayerDelegate?

          public typealias Props = PlayerProps
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "Declare each 'nonisolated' stored @JS property of a view on its own: @ExpoView keeps the value of each one in its own mutex",
          line: 3,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "A 'nonisolated' stored @JS property of a view can't have 'willSet' or 'didSet': @ExpoView keeps its value in a mutex, and the accessors of the mutex don't call observers. Remove them, or use a computed property that reads and writes a 'Mutex'",
          line: 4,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "A 'nonisolated' stored @JS property of a view needs a type annotation, such as ': Double': @ExpoView keeps its value in a mutex of that type, and it can read the type only from an annotation or a literal initial value",
          line: 7,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "A 'nonisolated' stored @JS property of a view can't be 'weak' or 'unowned': @ExpoView keeps its value in a mutex, which would keep a strong reference. Make the reference strong, or isolate the property to '@JavaScriptActor' instead of 'nonisolated'",
          line: 8,
          column: 3
        ),
      ]
    )
  }

  @Test
  func `A lazy, cached or static property of a view is reported and left out`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS lazy var title = ""
        @JS(.cached) var subtitle: String { "" }
        @JS static var count: Int { 0 }
      }
      """,
      expandedSource: """
        final class PlayerView: ExpoNativeView {
          lazy var title = ""
          @JavaScriptActor var subtitle: String { "" }
          static var count: Int { 0 }

          public typealias Props = PlayerProps
        }

        extension PlayerView: AnyNativeUIKitView {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS property of a view can't be 'lazy': JavaScript reads the value from the mounted view each time, so it can't keep the first value. Use a computed property or a stored property",
          line: 3,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "'.cached' doesn't apply to a property of a view: the value comes from the mounted view, so JavaScript reads it each time. Remove '.cached'",
          line: 4,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "A @JS member of a view can't be 'static' or 'class': JavaScript uses the members of a view on one mounted view. Make it an instance member, or move it to the module",
          line: 5,
          column: 3
        ),
      ]
    )
  }

  @Test
  func `A use of #script in a view is reported, and its member is left out`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS func title() -> String {
          #script("return 'Player';")
        }

        @JS var subtitle: String {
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
          @JavaScriptActor var subtitle: String {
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
      diagnostics: [(4, 5), (8, 5), (12, 5)].map { position in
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
            "A @JS member of the SwiftUI view 'SliderView' isn't bound to JavaScript: a SwiftUI view struct is recreated on each update, so put @JS members on a @MainActor @SharedObject subclass of 'ViewState' and bind it with '@ExpoView<Props, State>'",
          line: 3,
          column: 3
        )
      ]
    )
  }
}
