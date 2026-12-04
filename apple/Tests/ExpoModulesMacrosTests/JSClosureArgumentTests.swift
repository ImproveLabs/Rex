import ExpoModulesMacrosCore
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let macroSpecs: [String: MacroSpec] = [
  "JS": MacroSpec(type: JSMacro.self),
  "ExpoModule": MacroSpec(type: ExpoModuleMacro.self, conformances: ["AnyModule"]),
  "SharedObject": MacroSpec(type: SharedObjectMacro.self),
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

@Suite("@JS closure arguments")
struct JSClosureArgumentTests {
  @Test
  func `Non-throwing Void closure is wrapped with invokeDetached`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func subscribe(onChange: @escaping (Int) -> Void) {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func subscribe(onChange: @escaping (Int) -> Void) {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("subscribe") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "subscribe", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
              let arg0: @Sendable (Int) -> Void = { @Sendable p0 in
                arg0Callback.invokeDetached(p0, argumentCount: 1) { _values, _arguments, _runtime in
                  try _arguments.emplace(_values, at: 0, in: _runtime)
                }
              }
              self.subscribe(onChange: arg0)
            }
          }
        }
        """
    )
  }

  @Test
  func `Throwing closure blocks, decodes its result, and asserts both directions`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func measure(name: String, layout: (Point, Int) throws -> Size) throws {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func measure(name: String, layout: (Point, Int) throws -> Size) throws {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("measure") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 2 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "measure", received: arguments.count, required: 2, maximum: 2))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              let arg1Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 1), in: runtime)
              let arg1: @Sendable (Point, Int) throws -> Size = { @Sendable p0, p1 in
                try arg1Callback.invokeBlocking((p0, p1), argumentCount: 2, returning: Size.self) { _values, _arguments, _runtime in
                  try _arguments.emplace(_values.0, at: 0, in: _runtime)
                  try _arguments.emplace(_values.1, at: 1, in: _runtime)
                }
              }
              try self.measure(name: arg0, layout: arg1)
            }
          }

          private func _assertTypesConformance() {
            func measure(layout _: (some JavaScriptEncodable & ~Copyable).Type, layout _: (some JavaScriptDecodable & ~Copyable).Type) {
            }
            measure(layout: Point.self, layout: Size.self)
          }
        }
        """
    )
  }

  @Test
  func `Closure with one parameter passes it without a tuple and decodes an optional result`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func lookup(resolve: (String?) throws -> Size?) {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func lookup(resolve: (String?) throws -> Size?) {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("lookup") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "lookup", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
              let arg0: @Sendable (String?) throws -> Size? = { @Sendable p0 in
                try arg0Callback.invokeBlocking(p0, argumentCount: 1, returning: Size?.self) { _values, _arguments, _runtime in
                  try _arguments.emplace(_values, at: 0, in: _runtime)
                }
              }
              self.lookup(resolve: arg0)
            }
          }

          private func _assertTypesConformance() {
            func lookup(resolve _: (some JavaScriptDecodable & ~Copyable).Type) {
            }
            lookup(resolve: Size.self)
          }
        }
        """
    )
  }

  @Test
  func `Async throwing closure in an async function is created in the decode phase`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func load(fetch: @escaping @Sendable (Request) async throws -> Data) async throws -> Int { 0 }
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func load(fetch: @escaping @Sendable (Request) async throws -> Data) async throws -> Int { 0 }

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("load") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "load", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
              let arg0: @Sendable (Request) async throws -> Data = { @Sendable p0 in
                try await arg0Callback.invokeAsync(p0, returning: Data.self)
              }
              return { runtime in
                let result = try await self.load(fetch: arg0)
                return try await runtime.execute {
                  return try Int.encode(result, in: runtime)
                }
              }
            }
          }

          private func _assertTypesConformance() {
            func load(fetch _: (some JavaScriptEncodable & ~Copyable).Type, fetch _: (some JavaScriptDecodable & ~Copyable).Type) {
            }
            load(fetch: Request.self, fetch: Data.self)
          }
        }
        """
    )
  }

  @Test
  func `Non-throwing async closure reports a JS error through the callback`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func run(task: () async -> Void) {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func run(task: () async -> Void) {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("run") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "run", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
              let arg0: @Sendable () async -> Void = { @Sendable in
                do {
                  try await arg0Callback.invokeAsync()
                } catch {
                  arg0Callback.reportError(error)
                }
              }
              self.run(task: arg0)
            }
          }
        }
        """
    )
  }

  @Test
  func `Trailing optional closure is nil when omitted and decodes through decodeIfPresent`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func start(onDone: ((Bool) throws -> Void)?) {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func start(onDone: ((Bool) throws -> Void)?) {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("start") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 0 && arguments.count <= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "start", received: arguments.count, required: 0, maximum: 1))
              }
              switch arguments.count {
              case 0:
                self.start(onDone: nil)
              default:
                let arg0: (@Sendable (Bool) throws -> Void)?
                if let arg0Callback = try JavaScriptCallback.decodeIfPresent(arguments.borrowedValue(at: 0), in: runtime) {
                  arg0 = { @Sendable p0 in
                    try arg0Callback.invokeBlocking(p0, argumentCount: 1) { _values, _arguments, _runtime in
                      try _arguments.emplace(_values, at: 0, in: _runtime)
                    }
                  }
                } else {
                  arg0 = nil
                }
                self.start(onDone: arg0)
              }
            }
          }
        }
        """
    )
  }

  @Test
  func `@JS init wraps a closure argument the same way`() {
    assertExpansion(
      """
      @SharedObject
      public final class Watcher: SharedObject {
        @JS
        init(onEvent: @escaping (String) -> Void) {}
      }
      """,
      expandedSource: """
        public final class Watcher: SharedObject {
          @JavaScriptActor
          init(onEvent: @escaping (String) -> Void) {}

          nonisolated public override class var _jsName: String {
            "Watcher"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Watcher.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Watcher", received: arguments.count, required: 1, maximum: 1))
            }
            let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
            let arg0: @Sendable (String) -> Void = { @Sendable p0 in
              arg0Callback.invokeDetached(p0, argumentCount: 1) { _values, _arguments, _runtime in
                try _arguments.emplace(_values, at: 0, in: _runtime)
              }
            }
            return Watcher(onEvent: arg0)
          }
        }
        """
    )
  }

  @Test
  func `Ownership specifiers on closure parameters are stripped from the asserted types`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func observe(handler: (borrowing Point, consuming Size, sending Item) throws -> Void) {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func observe(handler: (borrowing Point, consuming Size, sending Item) throws -> Void) {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("observe") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "observe", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
              let arg0: @Sendable (borrowing Point, consuming Size, sending Item) throws -> Void = { @Sendable p0, p1, p2 in
                try arg0Callback.invokeBlocking((p0, p1, p2), argumentCount: 3) { _values, _arguments, _runtime in
                  try _arguments.emplace(_values.0, at: 0, in: _runtime)
                  try _arguments.emplace(_values.1, at: 1, in: _runtime)
                  try _arguments.emplace(_values.2, at: 2, in: _runtime)
                }
              }
              self.observe(handler: arg0)
            }
          }

          private func _assertTypesConformance() {
            func observe(handler _: (some JavaScriptEncodable & ~Copyable).Type, handler _: (some JavaScriptEncodable & ~Copyable).Type, handler _: (some JavaScriptEncodable & ~Copyable).Type) {
            }
            observe(handler: Point.self, handler: Size.self, handler: Item.self)
          }
        }
        """
    )
  }

  @Test
  func `Shared object method creates the closure after unwrapping the receiver`() {
    assertExpansion(
      """
      @SharedObject
      public final class Downloader: SharedObject {
        @JS
        func download(onProgress: @escaping (Double) async throws -> Void) async {}
      }
      """,
      expandedSource: """
        public final class Downloader: SharedObject {
          @JavaScriptActor
          func download(onProgress: @escaping (Double) async throws -> Void) async {}

          nonisolated public override class var _jsName: String {
            "Downloader"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Downloader.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("download") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Downloader.self)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "download", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
              let arg0: @Sendable (Double) async throws -> Void = { @Sendable p0 in
                try await arg0Callback.invokeAsync(p0)
              }
              return { _ in
                await _self.download(onProgress: arg0)
                return .undefined()
              }
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `Trailing optional closure in an async function gets a body per accepted arity`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func sync(onProgress: ((Double) -> Void)?) async throws -> Bool { true }
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func sync(onProgress: ((Double) -> Void)?) async throws -> Bool { true }

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("sync") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 0 && arguments.count <= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "sync", received: arguments.count, required: 0, maximum: 1))
              }
              switch arguments.count {
              case 0:
                return { runtime in
                  let result = try await self.sync(onProgress: nil)
                  return try await runtime.execute {
                    return try Bool.encode(result, in: runtime)
                  }
                }
              default:
                let arg0: (@Sendable (Double) -> Void)?
                if let arg0Callback = try JavaScriptCallback.decodeIfPresent(arguments.borrowedValue(at: 0), in: runtime) {
                  arg0 = { @Sendable p0 in
                    arg0Callback.invokeDetached(p0, argumentCount: 1) { _values, _arguments, _runtime in
                      try _arguments.emplace(_values, at: 0, in: _runtime)
                    }
                  }
                } else {
                  arg0 = nil
                }
                return { runtime in
                  let result = try await self.sync(onProgress: arg0)
                  return try await runtime.execute {
                    return try Bool.encode(result, in: runtime)
                  }
                }
              }
            }
          }
        }
        """
    )
  }

  @Test
  func `Defaulted closure parameter is left out of the call when omitted`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func run(onDone: @escaping () -> Void = {}) {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func run(onDone: @escaping () -> Void = {}) {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("run") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 0 && arguments.count <= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "run", received: arguments.count, required: 0, maximum: 1))
              }
              switch arguments.count {
              case 0:
                self.run()
              default:
                let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
                let arg0: @Sendable () -> Void = { @Sendable in
                  arg0Callback.invokeDetached()
                }
                self.run(onDone: arg0)
              }
            }
          }
        }
        """
    )
  }

  // MARK: - Diagnostics

  @Test
  func `Non-throwing closure that returns a value is an error with an insert-throws fix-it`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func sort(compare: (Int, Int) -> Bool) {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func sort(compare: (Int, Int) -> Bool) {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("sort") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "sort", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
              let arg0: @Sendable (Int, Int) -> Bool = { @Sendable p0, p1 in
                try arg0Callback.invokeBlocking((p0, p1), argumentCount: 2, returning: Bool.self) { _values, _arguments, _runtime in
                  try _arguments.emplace(_values.0, at: 0, in: _runtime)
                  try _arguments.emplace(_values.1, at: 1, in: _runtime)
                }
              }
              self.sort(compare: arg0)
            }
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS closure argument that returns a value must be 'throws': when the JavaScript function throws, the closure has no value to return",
          line: 5,
          column: 22,
          severity: .error,
          fixIts: [FixItSpec(message: "Mark the closure 'throws'")]
        )
      ]
    )
  }

  // The two tests below apply the fix-it and check the resulting source. They mark `@JS` on its own
  // rather than inside an `@ExpoModule` class: `assertMacroExpansion` maps a fix-it back onto the
  // original source through the node it is anchored to, and for a member that the enclosing
  // `@ExpoModule` expansion re-emits that mapping lands at the wrong offset.
  @Test
  func `The insert-throws fix-it marks a closure throws`() {
    assertExpansion(
      """
      @JS
      func sort(compare: (Int, Int) -> Bool) {}
      """,
      expandedSource: """
        func sort(compare: (Int, Int) -> Bool) {}
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS closure argument that returns a value must be 'throws': when the JavaScript function throws, the closure has no value to return",
          line: 2,
          column: 20,
          severity: .error,
          fixIts: [FixItSpec(message: "Mark the closure 'throws'")]
        )
      ],
      fixedSource: """
        @JS
        func sort(compare: (Int, Int) throws -> Bool) {}
        """
    )
  }

  @Test
  func `The insert-throws fix-it puts 'throws' after an existing 'async'`() {
    assertExpansion(
      """
      @JS
      func fetch(load: (String) async -> Int) {}
      """,
      expandedSource: """
        func fetch(load: (String) async -> Int) {}
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS closure argument that returns a value must be 'throws': when the JavaScript function throws, the closure has no value to return",
          line: 2,
          column: 18,
          severity: .error,
          fixIts: [FixItSpec(message: "Mark the closure 'throws'")]
        )
      ],
      fixedSource: """
        @JS
        func fetch(load: (String) async throws -> Int) {}
        """
    )
  }

  @Test
  func `Closures outside an argument position are errors`() {
    assertExpansion(
      """
      @JS
      func makeHandler() -> (Int) -> Void { { _ in } }
      @JS
      var onChange: (Int) -> Void = { _ in }
      @JS
      func subscribe(handlers: [(Int) -> Void]) {}
      """,
      expandedSource: """
        func makeHandler() -> (Int) -> Void { { _ in } }
        var onChange: (Int) -> Void = { _ in }
        func subscribe(handlers: [(Int) -> Void]) {}
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "A @JS function can't return a closure: a native closure can't be encoded to a JavaScript function",
          line: 2,
          column: 23,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS property can't have a closure type: a native closure can't be encoded to a JavaScript function",
          line: 4,
          column: 15,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A closure in a @JS argument must be the argument's own type, optionally wrapped in an optional. Closures inside other types, such as arrays or dictionaries, aren't supported",
          line: 6,
          column: 27,
          severity: .error
        ),
      ]
    )
  }

  @Test
  func `The typed throws fix-it replaces the typed throws with throws`() {
    assertExpansion(
      """
      @JS
      func run(callback: @escaping (Int) throws(MyError) -> Void) {}
      """,
      expandedSource: """
        func run(callback: @escaping (Int) throws(MyError) -> Void) {}
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS closure argument can't use typed throws: the error from JavaScript can be any error. Write 'throws' without a type",
          line: 2,
          column: 36,
          severity: .error,
          fixIts: [FixItSpec(message: "Replace 'throws(MyError)' with 'throws'")]
        )
      ],
      fixedSource: """
        @JS
        func run(callback: @escaping (Int) throws -> Void) {}
        """
    )
  }

  @Test
  func `Unsupported closure shapes are errors`() {
    assertExpansion(
      """
      @JS
      func a(callback: @MainActor (Int) -> Void) {}
      @JS
      func b(callback: (Int) throws(MyError) -> Void) {}
      @JS
      func c(callback: ((Int) -> Void) throws -> Void) {}
      @JS
      func d(callback: (Any) -> Void) {}
      @JS
      func e(callback: ([String: Any]?) throws -> [String: [Any]]) {}
      """,
      expandedSource: """
        func a(callback: @MainActor (Int) -> Void) {}
        func b(callback: (Int) throws(MyError) -> Void) {}
        func c(callback: ((Int) -> Void) throws -> Void) {}
        func d(callback: (Any) -> Void) {}
        func e(callback: ([String: Any]?) throws -> [String: [Any]]) {}
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "'@MainActor' isn't supported on a @JS closure argument. The closure calls JavaScript through its own thread hop, so only '@escaping' and '@Sendable' are allowed",
          line: 2,
          column: 18,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS closure argument can't use typed throws: the error from JavaScript can be any error. Write 'throws' without a type",
          line: 4,
          column: 24,
          severity: .error,
          fixIts: [FixItSpec(message: "Replace 'throws(MyError)' with 'throws'")]
        ),
        DiagnosticSpec(
          message: "A @JS closure argument can't take or return another closure",
          line: 6,
          column: 19,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS closure argument can't use the free-form 'Any'. Use a concrete type, or 'JavaScriptValue' to pass a JS value through unchanged",
          line: 8,
          column: 19,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS closure argument can't use the free-form '[String: Any]?'. Use a concrete type, or 'JavaScriptValue' to pass a JS value through unchanged",
          line: 10,
          column: 19,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS closure argument can't use the free-form '[String: [Any]]'. Use a concrete type, or 'JavaScriptValue' to pass a JS value through unchanged",
          line: 10,
          column: 45,
          severity: .error
        ),
      ]
    )
  }

  @Test
  func `inout, isolated and variadic closure parameters are errors`() {
    assertExpansion(
      """
      @JS
      func a(callback: (inout Int) throws -> Void) {}
      @JS
      func b(callback: (isolated Worker) throws -> Void) {}
      @JS
      func c(callback: (Int...) throws -> Void) {}
      """,
      expandedSource: """
        func a(callback: (inout Int) throws -> Void) {}
        func b(callback: (isolated Worker) throws -> Void) {}

        private func _assertTypesConformance_b() {
          func b(callback _: (some JavaScriptEncodable & ~Copyable).Type) {
          }
          b(callback: Worker.self)
        }
        func c(callback: (Int...) throws -> Void) {}
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS closure argument can't take an 'inout' parameter: its value is encoded and sent to JavaScript, which can't write it back or share its isolation",
          line: 2,
          column: 25,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS closure argument can't take an 'isolated' parameter: its value is encoded and sent to JavaScript, which can't write it back or share its isolation",
          line: 4,
          column: 28,
          severity: .error
        ),
        DiagnosticSpec(
          message: "A @JS closure argument can't take a variadic parameter. Use an array instead",
          line: 6,
          column: 19,
          severity: .error
        ),
      ]
    )
  }

  @Test
  func `Optional closure argument with ownership specifier expands without error`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func run(_ onDone: sending ((Int) -> Void)?, _ onCancel: borrowing ((Int) -> Void)?) {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func run(_ onDone: sending ((Int) -> Void)?, _ onCancel: borrowing ((Int) -> Void)?) {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("run") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 0 && arguments.count <= 2 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "run", received: arguments.count, required: 0, maximum: 2))
              }
              switch arguments.count {
              case 0:
                self.run(nil, nil)
              case 1:
                let arg0: (@Sendable (Int) -> Void)?
                if let arg0Callback = try JavaScriptCallback.decodeIfPresent(arguments.borrowedValue(at: 0), in: runtime) {
                  arg0 = { @Sendable p0 in
                    arg0Callback.invokeDetached(p0, argumentCount: 1) { _values, _arguments, _runtime in
                      try _arguments.emplace(_values, at: 0, in: _runtime)
                    }
                  }
                } else {
                  arg0 = nil
                }
                self.run(arg0, nil)
              default:
                let arg0: (@Sendable (Int) -> Void)?
                if let arg0Callback = try JavaScriptCallback.decodeIfPresent(arguments.borrowedValue(at: 0), in: runtime) {
                  arg0 = { @Sendable p0 in
                    arg0Callback.invokeDetached(p0, argumentCount: 1) { _values, _arguments, _runtime in
                      try _arguments.emplace(_values, at: 0, in: _runtime)
                    }
                  }
                } else {
                  arg0 = nil
                }
                let arg1: (@Sendable (Int) -> Void)?
                if let arg1Callback = try JavaScriptCallback.decodeIfPresent(arguments.borrowedValue(at: 1), in: runtime) {
                  arg1 = { @Sendable p0 in
                    arg1Callback.invokeDetached(p0, argumentCount: 1) { _values, _arguments, _runtime in
                      try _arguments.emplace(_values, at: 0, in: _runtime)
                    }
                  }
                } else {
                  arg1 = nil
                }
                self.run(arg0, arg1)
              }
            }
          }
        }
        """
    )
  }

  @Test
  func `Closure diagnostics and Fix-Its keep original source locations with both a specifier and an attribute`() {
    assertExpansion(
      """
      @JS
      func run(_ transform: sending @escaping (Int) -> Int) {}
      @JS
      func show(_ render: sending @MainActor (Int) -> Void) {}
      """,
      expandedSource: """
        func run(_ transform: sending @escaping (Int) -> Int) {}
        func show(_ render: sending @MainActor (Int) -> Void) {}
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS closure argument that returns a value must be 'throws': when the JavaScript function throws, the closure has no value to return",
          line: 2,
          column: 41,
          severity: .error,
          fixIts: [FixItSpec(message: "Mark the closure 'throws'")]
        ),
        DiagnosticSpec(
          message:
            "'@MainActor' isn't supported on a @JS closure argument. The closure calls JavaScript through its own thread hop, so only '@escaping' and '@Sendable' are allowed",
          line: 4,
          column: 29,
          severity: .error
        ),
      ],
      fixedSource: """
        @JS
        func run(_ transform: sending @escaping (Int) throws -> Int) {}
        @JS
        func show(_ render: sending @MainActor (Int) -> Void) {}
        """
    )
  }

  @Test
  func `Nested attributed and parenthesized closure unwraps cleanly without duplicating @Sendable`() {
    assertExpansion(
      """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func watch(onChange: @escaping (@Sendable (Int) -> Void)) async {}
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func watch(onChange: @escaping (@Sendable (Int) -> Void)) async {}

          nonisolated public static let _jsName = "MyModule"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("watch") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "watch", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0Callback = try JavaScriptCallback.decode(arguments.borrowedValue(at: 0), in: runtime)
              let arg0: @Sendable (Int) -> Void = { @Sendable p0 in
                arg0Callback.invokeDetached(p0, argumentCount: 1) { _values, _arguments, _runtime in
                  try _arguments.emplace(_values, at: 0, in: _runtime)
                }
              }
              return { _ in
                await self.watch(onChange: arg0)
                return .undefined()
              }
            }
          }
        }
        """
    )
  }
}
