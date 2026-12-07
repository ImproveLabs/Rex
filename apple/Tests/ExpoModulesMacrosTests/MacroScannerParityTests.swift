import Foundation
import Testing

@testable import ExpoModulesCLI

/// Automated parity tests verifying that what the Swift macros actually expand and bind matches
/// what `scan-exports` and `scan-packages` report across all macro types.
@Suite("Macro vs scanner parity")
struct MacroScannerParityTests {
  private func withFiles(
    _ files: [String: String],
    _ body: (URL) throws -> Void
  ) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "macro-scanner-parity-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }
    for (relativePath, contents) in files {
      let url = root.appendingPathComponent(relativePath)
      try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try contents.write(to: url, atomically: true, encoding: .utf8)
    }
    try body(root)
  }

  @Test
  func `Module, shared object, JSClass, record, union, view, and event bindings stay in parity`() throws {
    let sources: [String: String] = [
      "Parity.swift": """
      import ExpoModulesCore

      @ExpoModule("ParityMod", classes: [Cache.self, Shape.self])
      public final class ParityModule: Module {
        typealias Pair = (Int, String)
        typealias MaybePoint = (x: Double, y: Double)?

        @JS
        func greet(_ name: String, in runtime: borrowing JavaScriptRuntime) -> String { name }

        @JS("compute", .withAsync("computeAsync"))
        func perform(_ point: MaybePoint) -> Pair { (1, "") }

        @JS(symbol: .iterator)
        func makeIterator() -> Int { 0 }

        @JS
        var volume: Double = 1.0

        @JS(.cached)
        var version: String { "1.0" }

        @JS
        let constant: Int = 42

        @Event
        var onStatusChange: (Status) -> Void

        @Event("tick", .inline)
        var onTick: () -> Void
      }

      extension ParityModule {
        @Event(.blocking)
        var onFlush: (Int) -> Void
      }

      @SharedObject("JSCache")
      open class Cache: SharedObject {
        @JS
        init(name: String) {}

        @JS
        func get(_ key: String) -> String? { nil }

        @JS
        static func clearAll() {}
      }

      @JSClass("JSShape")
      open class Shape {
        @JS
        init(sides: Int) {}

        @JS
        func area() -> Double { 0 }
      }

      @Record
      public struct Options {
        var title: String
        var retries: Int = 3
        var note: String?
        private var secret: Int = 0
        static var shared: Int = 0
        var computed: Int { 1 }
      }

      @Union
      public enum Value {
        case text(String)
        case count(Int)
      }

      public enum Status: String, nonisolated Enumerable {
        case idle
        case running = "run"
      }

      @ViewProps
      public struct BaseProps {
        var enabled: Bool = true
        var onError: (String) -> Void = { _ in }
      }

      @ViewProps(extending: BaseProps.self)
      public struct CardProps {
        var title: String = ""
        var onTap: () -> Void = {}
      }

      @ExpoView<CardProps>("FancyCard")
      public final class CardView: ExpoNativeView {
        @JS("flipOver") func flip(animated: Bool) {}
        @JS nonisolated func isFlipped() -> Bool { false }
        @JS var side: String { "front" }
      }

      @ExpoView<CardProps>
      public struct SwiftUICardView: View {}
      """
    ]

    try withFiles(sources) { root in
      let expandedFiles = try expandFiles(options: ExpandOptions(paths: [root.path]), expander: .default).get().files
      let expandedFile = try #require(expandedFiles.first)
      #expect(expandedFile.diagnostics.isEmpty)
      let expandedSource = try #require(expandedFile.expansions.first?.source)

      let exports = scanExports(paths: [root.path]).exports
      let packages = scanPackages(paths: [root.path])

      // `@ExpoModule`: JS name, bound functions/properties/events (including extension events), classes.
      let module = try #require(exports.modules.first { $0.name == "ParityModule" })
      #expect(packages.modules.map(\.jsName) == [module.jsName])
      #expect(expandedSource.contains("_jsName = \"\(module.jsName)\""))
      #expect(module.functions.map(\.jsName) == ["greet", "compute", "computeAsync", nil])
      #expect(module.functions[0].parameters.map(\.name) == ["name"])
      #expect(module.functions[1].parameters[0].isOptional == true)
      for jsName in module.functions.compactMap(\.jsName) {
        #expect(expandedSource.contains("object.setProperty(\"\(jsName)\")"))
      }
      #expect(expandedSource.contains("JavaScriptSymbol.wellKnown(runtime, .iterator)"))
      #expect(module.properties.map(\.jsName) == ["volume", "version", "constant"])
      #expect(module.properties.map(\.isSettable) == [true, false, false])
      for jsName in module.properties.compactMap(\.jsName) {
        let definesNormal = expandedSource.contains("object.defineProperty(\"\(jsName)\"")
        let definesLazy = expandedSource.contains("object.defineLazyProperty(\"\(jsName)\"")
        #expect(definesNormal || definesLazy)
      }
      #expect(module.events.map(\.jsName) == ["statusChange", "tick", "flush"])
      #expect(expandedSource.contains("dispatcher._dispatch(\"statusChange\""))
      #expect(expandedSource.contains("dispatcher._dispatchInline(\"tick\""))
      #expect(expandedSource.contains("dispatcher._dispatchBlocking(\"flush\""))
      #expect(module.classes.map(\.jsName) == ["JSCache", "JSShape"])

      // `@SharedObject` and `@JSClass`: JS name and members match expanded hooks.
      let cache = try #require(exports.sharedObjects.first { $0.name == "Cache" })
      #expect(packages.sharedObjects.map(\.jsName) == [cache.jsName])
      #expect(expandedSource.contains("\"\(cache.jsName)\""))
      #expect(cache.initializer?.parameters.map(\.name) == ["name"])
      #expect(cache.functions.map(\.jsName) == ["get", "clearAll"])
      #expect(expandedSource.contains("prototype.setProperty(\"get\")"))
      #expect(expandedSource.contains("constructor.setProperty(\"clearAll\")"))

      let shape = try #require(exports.classes.first { $0.name == "Shape" })
      #expect(packages.classes.map(\.jsName) == [shape.jsName])
      #expect(shape.initializer?.parameters.map(\.name) == ["sides"])
      #expect(shape.functions.map(\.jsName) == ["area"])

      // `@Record`: reported fields match synthesized memberwise init & decode keys.
      let record = try #require(exports.records.first { $0.name == "Options" })
      #expect(record.properties.map(\.name) == ["title", "retries", "note"])
      for field in record.properties.map(\.name) {
        #expect(expandedSource.contains("\"\(field)\""))
      }
      #expect(!expandedSource.contains("\"secret\""))
      #expect(!expandedSource.contains("\"shared\""))
      #expect(!expandedSource.contains("\"computed\""))

      // `@Union`: reported cases match macro cases in order.
      let union = try #require(exports.unions.first { $0.name == "Value" })
      #expect(union.members.map(\.name) == ["text", "count"])

      // `@ViewProps` + `@ExpoView`: both UIKit class and SwiftUI struct reported identically.
      #expect(packages.views.map(\.jsName) == ["FancyCard", "SwiftUICardView"])
      #expect(exports.views.map(\.jsName) == ["FancyCard", "SwiftUICardView"])
      let cardView = try #require(exports.views.first { $0.name == "CardView" })
      #expect(cardView.props?.map(\.name) == ["title", "enabled"])
      #expect(cardView.events?.map(\.name) == ["onTap", "onError"])
      #expect(expandedSource.contains("_jsName = \"FancyCard\""))
      #expect(expandedSource.contains("case title"))
      #expect(expandedSource.contains("case enabled"))
      #expect(expandedSource.contains("\"onTap\""))
      #expect(expandedSource.contains("\"onError\""))
      // A UIKit view binds its `@JS` functions. A function on the main actor returns a promise, and a `nonisolated`
      // one returns its result synchronously.
      #expect(cardView.functions.map(\.jsName) == ["flipOver", "isFlipped"])
      #expect(cardView.functions.map(\.isAsync) == [true, false])
      #expect(expandedSource.contains("prototype.setProperty(\"flipOver\")"))
      #expect(expandedSource.contains("NativeViewReference<CardView>"))
      #expect(
        expandedSource.contains(
          "prototype.setProperty(\"isFlipped\") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot"
        )
      )
      // A property of a UIKit view binds a synchronous accessor, and the macro isolates it to `@JavaScriptActor`.
      #expect(cardView.properties.map(\.jsName) == ["side"])
      #expect(expandedSource.contains("@JavaScriptActor var side"))
      #expect(expandedSource.contains("prototype.defineProperty(\"side\""))
      #expect(expandedSource.contains("NativeViewReference<CardView>.decode(this, in: runtime).withMountedView"))
    }
  }

  @Test
  func `Invalid declarations rejected by macros are excluded by scan-exports and scan-packages`() throws {
    let sources: [String: String] = [
      "Invalid.swift": """
      import ExpoModulesCore

      @ExpoModule
      public struct StructModule {
        @JS func f() {}
      }

      @SharedObject
      public struct StructSharedObject {
        @JS func g() {}
      }

      @ExpoView
      public final class MissingPropsView: ExpoNativeView {}

      @ExpoModule
      public final class ValidModule: Module {
        @JS
        static func staticOnModule() {}

        @JS
        func genericFunc<T>(_ x: T) {}

        @JS
        var asyncProp: Int {
          get async { 1 }
        }

        @Event
        let letEvent: () -> Void

        @Event
        static var staticEvent: () -> Void

        @Event
        var multiA, multiB: () -> Void

        @Event(.inline, .blocking)
        var conflictingEvent: () -> Void

        @Event
        var closurePayloadEvent: ((Int) -> Void) -> Void

        @Event
        var asyncEvent: () async -> Void

        @Event
        var variadicEvent: (Int...) -> Void

        @Event
        var intKeyedEvent: (sending [Int: Any]) -> Void
      }

      @SharedObject
      public final class ValidObject: SharedObject {
        @JS
        init?(failable: Int) {}

        @JS
        init(asyncInit: Int) async {}

        @JS
        init<T>(genericInit: T) {}
      }
      """
    ]

    try withFiles(sources) { root in
      let expandedFiles = try expandFiles(options: ExpandOptions(paths: [root.path]), expander: .default).get().files
      let expandedFile = try #require(expandedFiles.first)
      let errors = expandedFile.diagnostics.filter { $0.severity == .error }
      let errorIDs = errors.compactMap(\.id)
      // Every invalid construct above triggers a macro error diagnostic.
      #expect(errors.count == 20)
      #expect(errors.contains { $0.message.contains("@ExpoModule can only be applied to a class") })
      #expect(errors.contains { $0.message.contains("@SharedObject can only be applied to a class") })
      #expect(errors.contains { $0.message.contains("@ExpoView requires its props type") })
      #expect(errors.contains { $0.message.contains("accessor macro can only be applied to a single variable") })
      #expect(errors.contains { $0.message.contains("peer macro can only be applied to a single variable") })
      #expect(
        errorIDs == [
          "js-outside-binding-class",
          "js-outside-binding-class",
          "js-module-static-member",
          "js-generic-member",
          "js-async-property",
          "event-on-let",
          "event-type-level",
          "event-conflicting-options",
          "event-closure-payload",
          "event-async-closure",
          "event-variadic-payload",
          "event-free-form-unsupported",
          "js-failable-initializer",
          "js-async-initializer",
          "js-generic-member",
        ]
      )

      let exports = scanExports(paths: [root.path]).exports
      let packages = scanPackages(paths: [root.path])

      #expect(packages.modules.map(\.name) == ["ValidModule"])
      #expect(packages.sharedObjects.map(\.name) == ["ValidObject"])
      #expect(packages.views.isEmpty)

      #expect(exports.modules.map(\.name) == ["ValidModule"])
      #expect(exports.sharedObjects.map(\.name) == ["ValidObject"])
      #expect(exports.views.isEmpty)

      let module = try #require(exports.modules.first)
      #expect(module.functions.isEmpty)
      #expect(module.properties.isEmpty)
      #expect(module.events.isEmpty)

      let object = try #require(exports.sharedObjects.first)
      #expect(object.initializer == nil)
    }
  }

  @Test
  func `Members written in JavaScript stay in parity`() throws {
    let sources: [String: String] = [
      "Script.swift": """
      import ExpoModulesCore

      @SharedObject
      open class Playlist: SharedObject {
        @JS
        func format(separator: String) -> String {
          #script("return separator;")
        }

        @JS(symbol: .iterator)
        func makeIterator() -> JavaScriptObject {
          #script("return this.titles[Symbol.iterator]();")
        }

        @JS
        var volume: Double {
          get { #script("return 1;") }
          set { #script("this._volume = newValue;") }
        }

        @JS
        var tag: String { #script("return 'Playlist';") }
      }
      """
    ]

    try withFiles(sources) { root in
      let expandedFiles = try expandFiles(options: ExpandOptions(paths: [root.path]), expander: .default).get().files
      let expandedFile = try #require(expandedFiles.first)
      #expect(expandedFile.diagnostics.isEmpty)
      let expandedSource = try #require(expandedFile.expansions.first?.source)

      let playlist = try #require(scanExports(paths: [root.path]).exports.sharedObjects.first)
      #expect(playlist.functions.map(\.jsName) == ["format", nil])
      #expect(playlist.functions[0].parameters.map(\.name) == ["separator"])
      #expect(expandedSource.contains("prototype.setProperty(\"format\", value: runtime.eval("))
      #expect(
        expandedSource.contains("JavaScriptPropNameID(runtime, symbol: JavaScriptSymbol.wellKnown(runtime, .iterator))")
      )

      // A setter written in JavaScript makes the property settable, as in the binding.
      #expect(playlist.properties.map(\.jsName) == ["volume", "tag"])
      #expect(playlist.properties.map(\.isSettable) == [true, false])
      #expect(expandedSource.contains("volumeDescriptor.setProperty(\"set\", value: runtime.eval("))
      #expect(!expandedSource.contains("tagDescriptor.setProperty(\"set\""))
    }
  }

  @Test
  func `@MainActor @SharedObject members stay in parity`() throws {
    let sources: [String: String] = [
      "Controller.swift": """
      import ExpoModulesCore

      @MainActor
      @SharedObject
      public final class Controller: SharedObject {
        @JS var note: String = ""
        @JS func focus() {}
        @JS nonisolated func ping() -> String { "pong" }
        @JS func scriptPing() -> String { #script("return 'js';") }
      }
      """
    ]

    try withFiles(sources) { root in
      let expandedFiles = try expandFiles(options: ExpandOptions(paths: [root.path]), expander: .default).get().files
      let expandedFile = try #require(expandedFiles.first)
      #expect(expandedFile.diagnostics.isEmpty)
      let expandedSource = try #require(expandedFile.expansions.first?.source)

      let exports = scanExports(paths: [root.path]).exports
      let controller = try #require(exports.sharedObjects.first)
      #expect(controller.superclass == nil)
      #expect(controller.properties.map(\.jsName) == ["note"])
      #expect(controller.functions.map(\.jsName) == ["focus", "ping", "scriptPing"])
      #expect(controller.functions.map(\.isAsync) == [true, false, false])
      #expect(expandedSource.contains("await _self.focus()"))
      #expect(expandedSource.contains("let value = _self.ping()"))
      #expect(expandedSource.contains("prototype.setProperty(\"scriptPing\", value: runtime.eval("))
    }
  }

  @Test
  func `@ViewState and @ExpoView<Props, State> stay in parity`() throws {
    let sources: [String: String] = [
      "State.swift": """
      import ExpoModulesCore

      @ViewProps
      public struct InputProps {
        var text: String = ""
      }

      @ViewState
      public final class InputState: ViewState<InputProps> {
        @JS nonisolated var draft: String = ""
        @JS @JavaScriptActor var note: String = ""
        @JS func focus() {}
        @JS nonisolated func ping() -> String { "pong" }
      }

      @ExpoView<InputProps, InputState>
      public struct InputView: View {
        public var body: some View { EmptyView() }
      }
      """
    ]

    try withFiles(sources) { root in
      let expandedFiles = try expandFiles(options: ExpandOptions(paths: [root.path]), expander: .default).get().files
      let expandedFile = try #require(expandedFiles.first)
      #expect(expandedFile.diagnostics.isEmpty)
      let expandedSource = try #require(expandedFile.expansions.first?.source)

      let packages = scanPackages(paths: [root.path])
      #expect(packages.sharedObjects.isEmpty)
      #expect(packages.views.map(\.name) == ["InputView"])

      let exports = scanExports(paths: [root.path]).exports
      #expect(exports.sharedObjects.isEmpty)
      let view = try #require(exports.views.first { $0.name == "InputView" })
      #expect(view.functions.map(\.jsName) == ["focus", "ping"])
      #expect(view.functions.map(\.isAsync) == [true, false])
      #expect(view.properties.map(\.jsName) == ["draft", "note"])
      #expect(expandedSource.contains("public nonisolated override class var _hasJSMembers: Bool"))
      #expect(expandedSource.contains("NativeViewReference<InputState>.decode(this, in: runtime)"))
      #expect(expandedSource.contains("try await _view.call"))
      #expect(expandedSource.contains("public typealias StateType = InputState"))
      #expect(expandedSource.contains("@ObservedObject public var state: StateType"))
    }
  }
}
