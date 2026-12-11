import ExpoModulesMacrosCore
import Foundation
import Testing

@testable import ExpoModulesCLI

@Suite("expand")
struct ExpandTests {
  private let module = """
    import ExpoModulesCore

    @ExpoModule
    public final class MyModule: Module {
      @JS
      func greet(name: String) -> String { "Hi" }

      @JS
      func add(_ a: Double, _ b: Double) -> Double { a + b }

      @Record
      struct Options {
        var verbose: Bool = false
      }
    }
    """

  @Test
  func `Expands the whole file without symbols`() throws {
    let result = expandMacros(source: module, file: "MyModule.swift", symbols: [])
    #expect(result.file == "MyModule.swift")
    #expect(result.diagnostics.isEmpty)
    let expansion = try #require(result.expansions.only)
    #expect(expansion.symbol == nil)
    #expect(expansion.source.contains("nonisolated public static let _jsName = \"MyModule\""))
    #expect(expansion.source.contains("object.setProperty(\"greet\")"))
    #expect(expansion.source.contains("object.setProperty(\"add\")"))
    #expect(expansion.source.contains("extension MyModule.Options: nonisolated Record {"))
    #expect(!expansion.source.contains("@JS"))
  }

  @Test
  func `Passes the Sendable and AnySharedObject conformances like the compiler`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {}

      @SharedObject
      public final class Cache: SharedObject {}

      @SharedObject
      public final class Session: SharedObject, @unchecked Sendable {}
      """
    let result = expandMacros(source: source, file: "MyModule.swift", symbols: [])
    let expansion = try #require(result.expansions.only)
    #expect(expansion.source.contains("extension MyModule: @unchecked Sendable {"))
    #expect(expansion.source.contains("extension Cache: @unchecked Sendable {"))
    #expect(!expansion.source.contains("extension Session"))
    // Both shared objects inherit `AnySharedObject` from `SharedObject`.
    #expect(!expansion.source.contains(": nonisolated AnySharedObject"))
  }

  @Test
  func
    `Treats a @JSClass class whose superclass in the file has a JavaScript class as a subclass, and reports one below a shared object`()
    throws
  {
    let source = """
      @JSClass
      open class Shape {}

      open class Plain: Shape {}

      @JSClass
      public final class Circle: Plain {}

      @JSClass
      public final class Store: SharedObject {}

      @SharedObject
      open class SharedStore: SharedObject {}

      open class PlainStore: SharedStore {}

      @JSClass
      public final class BelowStore: PlainStore {}
      """
    let result = expandMacros(source: source, file: "Shapes.swift", symbols: [])
    let expansion = try #require(result.expansions.only)
    #expect(expansion.source.contains("nonisolated open class var _jsSuperclassType"))
    #expect(expansion.source.contains("extension Shape: nonisolated AnyJavaScriptClass,"))
    #expect(expansion.source.contains("extension Shape: @unchecked Sendable {"))
    // `Circle` inherits from `Shape` through `Plain`, which has no macro.
    #expect(expansion.source.contains("public override class var _jsName: String {\n    \"Circle\""))
    #expect(!expansion.source.contains("extension Circle"))
    // A class below a shared object is reported, also through `PlainStore`, which has no macro, and gets
    // nothing.
    let reported = result.diagnostics.filter { $0.message.hasPrefix("A @JSClass class can't be a shared object") }
    #expect(reported.map(\.line) == [9, 17])
    #expect(!expansion.source.contains("extension Store"))
    #expect(!expansion.source.contains("extension BelowStore"))
  }

  @Test
  func `Finds the superclass of a @JSClass class by its name in the scope of the class`() throws {
    let source = """
      public enum A {
        @SharedObject
        open class Store: SharedObject {}
      }

      public enum B {
        open class Store {}
      }

      @JSClass
      public final class Plain: B.Store {}

      @JSClass
      public final class Shared: A.Store {}

      extension A {
        @JSClass
        public final class Nested: Store {}
      }

      extension B {
        @JSClass
        public final class Local: Store {}
      }
      """
    let result = expandMacros(source: source, file: "Stores.swift", symbols: [])
    let expansion = try #require(result.expansions.only)
    // `B.Store` has no JavaScript class, also though `A.Store` is a shared object.
    #expect(expansion.source.contains("extension Plain: nonisolated AnyJavaScriptClass,"))
    #expect(expansion.source.contains("extension B.Local: nonisolated AnyJavaScriptClass,"))
    let reported = result.diagnostics.filter { $0.message.hasPrefix("A @JSClass class can't be a shared object") }
    #expect(reported.map(\.line) == [13, 17])
  }

  @Test
  func `Treats a @JSClass class whose superclass is in another expanded file as a subclass`() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "macros-expand-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    try "@JSClass\nopen class Shape {}\n".write(
      to: root.appendingPathComponent("Shape.swift"),
      atomically: true,
      encoding: .utf8
    )
    let circle = "@JSClass\npublic final class Circle: Shape {}\n"
    try circle.write(to: root.appendingPathComponent("Circle.swift"), atomically: true, encoding: .utf8)

    let files = try expandFiles(options: ExpandOptions(paths: [root.path]), expander: .default).get().files
    let circleExpansion = try #require(files.first { $0.file.hasSuffix("Circle.swift") }?.expansions.only)
    #expect(circleExpansion.source.contains("public override class var _jsName"))
    #expect(!circleExpansion.source.contains("extension Circle"))

    // Alone, the file has no superclass with a JavaScript class, so `Circle` is a root.
    let alone = try #require(expandMacros(source: circle, file: "Circle.swift", symbols: []).expansions.only)
    #expect(alone.source.contains("nonisolated public class var _jsName"))
    #expect(alone.source.contains("extension Circle: nonisolated AnyJavaScriptClass,"))
  }

  @Test
  func `A member symbol expands the type with only that member`() throws {
    let result = expandMacros(source: module, file: "MyModule.swift", symbols: ["MyModule.greet"])
    let expansion = try #require(result.expansions.only)
    #expect(expansion.symbol == "MyModule.greet")
    #expect(expansion.source.hasPrefix("public final class MyModule: Module {"))
    #expect(expansion.source.contains("object.setProperty(\"greet\")"))
    #expect(!expansion.source.contains("add"))
    #expect(!expansion.source.contains("struct Options"))
  }

  @Test
  func `A nested type symbol prints the type without its indentation and the extensions its macros add`() throws {
    let result = expandMacros(source: module, file: "MyModule.swift", symbols: ["MyModule.Options"])
    let expansion = try #require(result.expansions.only)
    #expect(expansion.source.hasPrefix("struct Options {\n  var verbose: Bool = false\n"))
    #expect(expansion.source.contains("\n}\n\nextension MyModule.Options: nonisolated Record {"))
    #expect(!expansion.source.contains("_jsName"))
  }

  @Test
  func `A member inside #if keeps the #if block`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        #if os(iOS)
        @JS
        func vibrate() {}
        #endif

        @JS
        func other() {}
      }
      """
    let result = expandMacros(source: source, file: "MyModule.swift", symbols: ["MyModule.vibrate"])
    let expansion = try #require(result.expansions.only)
    #expect(expansion.source.contains("#if os(iOS)"))
    #expect(expansion.source.contains("func vibrate()"))
    #expect(!expansion.source.contains("other"))
  }

  @Test
  func `A symbol that the file doesn't declare has no expansion`() {
    let result = expandMacros(source: module, file: "MyModule.swift", symbols: ["MyModule.missing", "Other"])
    #expect(result.expansions.isEmpty)
  }

  @Test
  func `Reports macro diagnostics at their location in the original file`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func ok() {}

        @Record
        enum Wrong { case a }
      }
      """
    let result = expandMacros(source: source, file: "MyModule.swift", symbols: [])
    let diagnostic = try #require(result.diagnostics.only)
    #expect(diagnostic.severity == .error)
    #expect(diagnostic.message == "@Record can only be applied to a struct or class")
    #expect(diagnostic.line == 6)
    #expect(diagnostic.column == 3)
  }

  @Test
  func `Reports #script diagnostics at their location, also in members that a class macro rebuilds`() {
    // `@ExpoModule` marks `first` and `second` unavailable, so the macro system expands their `#script` in
    // rebuilt members, which aren't in the file. The scripts have the same text, so only their members tell
    // them apart. `third` has no `@JS`, so it isn't rebuilt.
    let source = """
      @ExpoModule
      public final class Tools {
        @JS
        func first() -> String {
          #script(source)
        }

        @JS
        func second() -> String {
          #script(source)
        }

        func third() -> String {
          #script(source)
        }
      }
      """
    let result = expandMacros(source: source, file: "Tools.swift", symbols: [])
    let literalErrors = result.diagnostics.filter { $0.message.hasPrefix("#script takes") }
    #expect(literalErrors.map(\.line) == [5, 10, 14])
    #expect(literalErrors.map(\.column) == [5, 5, 5])
  }

  @Test
  func `Reports #script diagnostics at their location in the same member of two classes`() {
    // The members have the same text, so only their positions in the file tell them apart.
    let source = """
      @ExpoModule
      public final class First {
        @JS
        func run() -> String {
          #script(source)
        }
      }

      @ExpoModule
      public final class Second {
        @JS
        func run() -> String {
          #script(source)
        }
      }
      """
    let result = expandMacros(source: source, file: "Tools.swift", symbols: [])
    let literalErrors = result.diagnostics.filter { $0.message.hasPrefix("#script takes") }
    #expect(literalErrors.map(\.line) == [5, 13])
    #expect(literalErrors.map(\.column) == [5, 5])
  }

  @Test
  func `With symbols, reports only the diagnostics inside their declarations`() {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func ok() {}

        @Record
        enum Wrong { case a }
      }
      """
    #expect(expandMacros(source: source, file: "f.swift", symbols: ["MyModule.ok"]).diagnostics.isEmpty)
    #expect(expandMacros(source: source, file: "f.swift", symbols: ["MyModule.Wrong"]).diagnostics.count == 1)
    #expect(expandMacros(source: source, file: "f.swift", symbols: ["MyModule"]).diagnostics.count == 1)
  }

  @Test
  func `Reports a diagnostic in a member at its line, also when the module adds attributes to the member`() throws {
    // `@ExpoModule` adds `@JavaScriptActor` to `take`, so the `@JS` macro gets a declaration with one
    // more line. The same declaration at the top level gets no attribute.
    let source = """
      @JS
      func take(callbacks: [() -> Void]) {}

      @ExpoModule
      public final class MyModule: Module {
        @JS
        func take(callbacks: [() -> Void]) {}

        @JS func takeOnOneLine(callbacks: [() -> Void]) {}
      }
      """
    let diagnostics = expandMacros(source: source, file: "f.swift", symbols: []).diagnostics
    #expect(diagnostics.map { [$0.line, $0.column] } == [[2, 23], [7, 25], [9, 38]])

    let member = expandMacros(source: source, file: "f.swift", symbols: ["MyModule.take"]).diagnostics
    #expect(member.map { [$0.line, $0.column] } == [[7, 25]])
  }

  @Test
  func `Maps the edits of a Fix-It to the bytes that it changes in the original file`() throws {
    // `@ExpoModule` adds `@JavaScriptActor` to `load`, so the declaration that `@JS` gets is longer
    // than the one in the file, and the Fix-It replaces the whole signature.
    let source = """
      @JS(.concurrent)
      func load() throws -> Int { 1 }

      @ExpoModule
      public final class MyModule: Module {
        @JS(.concurrent)
        func load() throws -> Int { 1 }

        @JS
        func map(_ transform: (Int) -> Int) {}
      }
      """
    let diagnostics = expandMacros(source: source, file: "f.swift", symbols: []).diagnostics
    #expect(
      diagnostics.map(\.fixIts) == [
        ["Mark the function 'async'"], ["Mark the function 'async'"], ["Mark the closure 'throws'"],
      ]
    )
    let edits = try diagnostics.map { try #require($0.fixItEdits.only?.only) }
    // Each edit inserts the keyword in front of `throws` or `->`, and replaces the 8 bytes after it
    // with themselves, so that `fix` can check them.
    #expect(edits.map(\.original) == ["throws -", "throws -", "-> Int) "])
    #expect(edits.map(\.replacement) == ["async throws -", "async throws -", "throws -> Int) "])
    let text = Array(source.utf8)
    #expect(edits.allSatisfy { text[$0.offset...].starts(with: Array($0.original.utf8)) })
  }

  @Test
  func `A syntax error has no Fix-It edits`() throws {
    let result = expandMacros(source: "struct S {\n  func f( {}\n}\n", file: "f.swift", symbols: [])
    #expect(result.diagnostics.contains { !$0.fixIts.isEmpty })
    #expect(result.diagnostics.allSatisfy { $0.fixItEdits.isEmpty })
  }

  @Test
  func `Reports a diagnostic and maps a Fix-It in a property that swift-syntax rewrites before a macro gets it`() throws
  {
    // The closure in the initializer of `onA` makes the macro system rewrite the property, so the
    // declaration that `@Event` gets doesn't map back to the file by its start.
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @Event let onA: F = make { 1 }
        @Event let onB: F
      }
      """
    let diagnostics = expandMacros(source: source, file: "f.swift", symbols: []).diagnostics
    #expect(diagnostics.map { [$0.line, $0.column] } == [[3, 10], [4, 10]])
    let text = Array(source.utf8)
    let edits = try diagnostics.map { try #require($0.fixItEdits.only?.only) }
    #expect(edits.allSatisfy { text[$0.offset...].starts(with: Array($0.original.utf8)) })
    #expect(edits.allSatisfy { $0.original.hasPrefix("let") && $0.replacement.hasPrefix("var") })
  }

  @Test
  func `A member symbol keeps the type aliases of its type`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        typealias Point = (x: Double, y: Double)

        @JS
        func move(to point: Point) {}
      }
      """
    let expansion = try #require(
      expandMacros(source: source, file: "f.swift", symbols: ["MyModule.move"]).expansions.only
    )
    #expect(expansion.source.contains("typealias Point = (x: Double, y: Double)"))
    #expect(expansion.source.contains("JavaScriptValue.decodeTuple("))
  }

  @Test
  func `A member in an extension prints only that extension`() throws {
    let source = """
      extension MyModule {
        @JS
        func fromExtension() {}
      }

      extension MyModule {
        func helper() {}
      }
      """
    let expansion = try #require(
      expandMacros(source: source, file: "f.swift", symbols: ["MyModule.fromExtension"]).expansions.only
    )
    #expect(expansion.source.contains("func fromExtension()"))
    #expect(!expansion.source.contains("helper"))
  }

  @Test
  func `A nested type symbol leaves out the extensions of a top-level type with the same name`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @Record
        struct Options {
          var verbose: Bool = false
        }
      }

      @Record
      struct Options {
        var top: Int = 0
      }
      """
    let expansion = try #require(
      expandMacros(source: source, file: "f.swift", symbols: ["MyModule.Options"]).expansions.only
    )
    #expect(expansion.source.contains("extension MyModule.Options: nonisolated Record {"))
    #expect(!expansion.source.contains("extension Options: nonisolated Record {"))
  }

  @Test
  func `A member symbol is written without backticks`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @JS
        func `default`() {}
      }
      """
    let result = expandMacros(source: source, file: "f.swift", symbols: ["MyModule.default"])
    #expect(result.expansions.only?.symbol == "MyModule.default")
  }

  @Test
  func `Reports syntax errors in the file`() throws {
    let result = expandMacros(source: "struct S {\n  func f( {}\n}\n", file: "f.swift", symbols: [])
    #expect(result.diagnostics.contains { $0.severity == .error && $0.line == 2 })
  }

  @Test
  func `Expands @ExpoModulesCore-qualified macro attributes and leaves other modules untouched`() throws {
    let source = """
      @ExpoModulesCore.ExpoModule
      public final class MyModule: Module {
        @ExpoModulesCore.JS
        func greet(name: String) -> String { "Hi" }

        @ExpoModulesCore.Event
        var onTick: () -> Void

        @ExpoModulesCore.Record
        struct Options {
          var verbose: Bool = false
        }
      }

      @ExpoModulesCore.ViewProps
      struct CardProps {
        var title: String = ""
      }

      @ExpoModulesCore.ExpoView<CardProps>
      public final class CardView: ExpoNativeView {}

      @ExpoModulesCore.JSClass
      open class Shape {}

      @ExpoModulesCore.JSClass
      public final class Circle: Shape {}

      @ExpoModulesCore.SharedObject
      open class BaseStore: SharedObject {}

      @ExpoModulesCore.JSClass
      public final class BadSubStore: BaseStore {}

      @OtherModule.ExpoModule
      public final class Unrelated {}

      let typeAttr: @ExpoModulesCore.JS () -> Void
      """
    let result = expandMacros(source: source, file: "Qualified.swift", symbols: [])
    let expansion = try #require(result.expansions.only)
    #expect(expansion.source.contains("nonisolated public static let _jsName = \"MyModule\""))
    #expect(expansion.source.contains("object.setProperty(\"greet\")"))
    #expect(expansion.source.contains("dispatcher._dispatch(\"tick\")"))
    #expect(expansion.source.contains("extension MyModule.Options: nonisolated Record {"))
    #expect(expansion.source.contains("extension CardProps: nonisolated AnyViewProps {"))
    #expect(expansion.source.contains("public typealias Props = CardProps"))
    #expect(expansion.source.contains("extension Shape: nonisolated AnyJavaScriptClass,"))
    #expect(expansion.source.contains("public override class var _jsName: String {\n    \"Circle\""))
    #expect(!expansion.source.contains("extension Circle"))
    #expect(expansion.source.contains("@OtherModule.ExpoModule"))
    #expect(expansion.source.contains("let typeAttr: @ExpoModulesCore.JS () -> Void"))
    let reported = result.diagnostics.filter { $0.message.hasPrefix("A @JSClass class can't be a shared object") }
    #expect(reported.map { [$0.line, $0.column] } == [[32, 1]])
  }

  @Test
  func `Reports diagnostics at the original column after @ExpoModulesCore-qualified attributes`() throws {
    let source = """
      @ExpoModulesCore.ExpoModule
      public final class MyModule: Module {
        @ExpoModulesCore.JS func take(callbacks: [() -> Void]) {}
      }
      """
    let diagnostics = expandMacros(source: source, file: "Qualified.swift", symbols: []).diagnostics
    #expect(diagnostics.map { [$0.line, $0.column] } == [[3, 45]])
  }

  @Test
  func `Treats subclasses of AnySharedObject as shared objects in expandHints`() throws {
    let source = """
      open class DirectBase: AnySharedObject {}

      @JSClass
      public final class SubDirect: DirectBase {}

      open class ConformingBase: NSObject, ExpoModulesCore.AnySharedObject {}

      @JSClass
      public final class SubConforming: ConformingBase {}

      open class NonisolatedBase: NSObject, nonisolated AnySharedObject {}

      @JSClass
      public final class SubNonisolated: NonisolatedBase {}

      @JSClass
      public final class DirectNonisolated: nonisolated AnySharedObject {}
      """
    let result = expandMacros(source: source, file: "SharedBases.swift", symbols: [])
    let reported = result.diagnostics.filter { $0.message.hasPrefix("A @JSClass class can't be a shared object") }
    #expect(reported.map(\.line) == [3, 8, 13, 16])
    let expansion = try #require(result.expansions.only)
    #expect(!expansion.source.contains("extension SubDirect"))
    #expect(!expansion.source.contains("extension SubConforming"))
    #expect(!expansion.source.contains("extension SubNonisolated"))
    #expect(!expansion.source.contains("extension DirectNonisolated"))
  }

  @Test
  func `Includes synthesized extensions when expanding a backticked type symbol`() throws {
    let source = """
      @Record
      struct `Default` {
        var count: Int = 0
      }

      enum `Outer` {
        @Record
        struct `Default` {
          var flag: Bool = false
        }
      }

      extension `MyModule` {
        @JS
        func greet() {}
      }
      """
    let top = try #require(expandMacros(source: source, file: "f.swift", symbols: ["Default"]).expansions.only)
    #expect(top.source.contains("struct `Default` {"))
    #expect(top.source.contains("extension `Default`: nonisolated Record {"))

    let nested = try #require(expandMacros(source: source, file: "f.swift", symbols: ["Outer.Default"]).expansions.only)
    #expect(nested.source.contains("struct `Default` {"))
    #expect(nested.source.contains("extension `Outer`.`Default`: nonisolated Record {"))

    let member = try #require(
      expandMacros(source: source, file: "f.swift", symbols: ["MyModule.greet"]).expansions.only
    )
    #expect(member.source.contains("extension `MyModule` {"))
    #expect(member.source.contains("func greet() {}"))
  }

  @Test
  func `Expands a file in a directory that uses only #script`() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "macros-expand-script-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

    try "struct Helper {\n  func run() -> String {\n    #script(\"return 'x';\")\n  }\n}\n".write(
      to: root.appendingPathComponent("Helper.swift"),
      atomically: true,
      encoding: .utf8
    )
    try "struct Plain {}\n".write(to: root.appendingPathComponent("Plain.swift"), atomically: true, encoding: .utf8)

    let files = try expandFiles(options: ExpandOptions(paths: [root.path]), expander: .default).get().files
    let helper = try #require(files.only)
    #expect(helper.file.hasSuffix("Helper.swift"))
    #expect(helper.diagnostics.map { [$0.line, $0.column] } == [[3, 5]])
  }

  @Test
  func `Loads skipped plain-class files for ExpandHints in expandFiles`() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "macros-expand-plain-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

    try "@JSClass\nopen class Shape {}\n".write(
      to: root.appendingPathComponent("Shape.swift"),
      atomically: true,
      encoding: .utf8
    )
    try "open class Intermediate: Shape {}\n".write(
      to: root.appendingPathComponent("Intermediate.swift"),
      atomically: true,
      encoding: .utf8
    )
    try "@JSClass\npublic final class Circle: Intermediate {}\n".write(
      to: root.appendingPathComponent("Circle.swift"),
      atomically: true,
      encoding: .utf8
    )
    try "open class SharedBridge: SharedObject {}\n".write(
      to: root.appendingPathComponent("SharedBridge.swift"),
      atomically: true,
      encoding: .utf8
    )
    try "@JSClass\npublic final class BadSub: SharedBridge {}\n".write(
      to: root.appendingPathComponent("BadSub.swift"),
      atomically: true,
      encoding: .utf8
    )
    try "open class ConformingSharedBridge: SharedBridge, AnyJavaScriptClass {}\n".write(
      to: root.appendingPathComponent("ConformingSharedBridge.swift"),
      atomically: true,
      encoding: .utf8
    )
    try "@JSClass\npublic final class BadConformingSub: ConformingSharedBridge {}\n".write(
      to: root.appendingPathComponent("BadConformingSub.swift"),
      atomically: true,
      encoding: .utf8
    )

    let files = try expandFiles(options: ExpandOptions(paths: [root.path]), expander: .default).get().files
    // Plain-class files are loaded for hints only, not emitted in expanded output.
    #expect(
      !files.contains {
        $0.file.hasSuffix("Intermediate.swift") || $0.file.hasSuffix("SharedBridge.swift")
          || $0.file.hasSuffix("ConformingSharedBridge.swift")
      }
    )
    let circleExpansion = try #require(files.first { $0.file.hasSuffix("Circle.swift") }?.expansions.only)
    #expect(circleExpansion.source.contains("public override class var _jsName"))
    #expect(!circleExpansion.source.contains("extension Circle"))

    let badSubFile = try #require(files.first { $0.file.hasSuffix("BadSub.swift") })
    #expect(badSubFile.diagnostics.contains { $0.message.hasPrefix("A @JSClass class can't be a shared object") })

    let badConformingSubFile = try #require(files.first { $0.file.hasSuffix("BadConformingSub.swift") })
    #expect(
      badConformingSubFile.diagnostics.contains {
        $0.message.hasPrefix("A @JSClass class can't be a shared object")
      }
    )
  }

  @Test
  func `Recognizes direct AnyJavaScriptClass conformance and compositions in expandHints`() throws {
    let source = """
      open class ManualRoot: AnyJavaScriptClass {}

      @JSClass
      public final class SubOfManual: ManualRoot {}

      @JSClass
      open class DirectJSRoot: AnyJavaScriptClass {}

      open class ComposedShared: NSObject, (AnySharedObject & Sendable) {}

      @JSClass
      public final class SubOfComposedShared: ComposedShared {}
      """
    let result = expandMacros(source: source, file: "Hints.swift", symbols: [])
    let expansion = try #require(result.expansions.only)
    // `SubOfManual` inherits `AnyJavaScriptClass` from `ManualRoot`, so it is a subclass, not a shared object.
    #expect(expansion.source.contains("public override class var _jsName: String {\n    \"SubOfManual\""))
    #expect(!expansion.source.contains("extension SubOfManual"))
    // `DirectJSRoot` conforms directly to `AnyJavaScriptClass`, so it remains a root.
    #expect(expansion.source.contains("nonisolated open class var _jsName: String {\n    \"DirectJSRoot\""))
    // `SubOfComposedShared` inherits from a shared object through a protocol composition.
    let reported = result.diagnostics.filter { $0.message.hasPrefix("A @JSClass class can't be a shared object") }
    #expect(reported.map(\.line) == [11])
  }

  @Test
  func `Filters --symbol diagnostics by exact source offset when two declarations share a line`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @JS(.concurrent) func first() {}; @JS(.concurrent) func second() {}
      }
      """
    let firstDiags = expandMacros(source: source, file: "f.swift", symbols: ["MyModule.first"]).diagnostics
    #expect(firstDiags.count == 1)
    #expect(firstDiags.first?.column == 3)

    let secondDiags = expandMacros(source: source, file: "f.swift", symbols: ["MyModule.second"]).diagnostics
    #expect(secondDiags.count == 1)
    #expect(secondDiags.first?.column == 37)
  }

  @Test
  func `Expanding --symbol Type.init in an extension does not dump the unpruned primary type`() throws {
    let source = """
      @Record
      struct Options {
        var name: String = ""
        var count: Int = 0
      }

      extension Options {
        init(custom: Int) {
          self.count = custom
        }
      }
      """
    let expansion = try #require(
      expandMacros(source: source, file: "Options.swift", symbols: ["Options.init"]).expansions.only
    )
    #expect(expansion.source.contains("extension Options {"))
    #expect(expansion.source.contains("init(custom: Int)"))
    #expect(!expansion.source.contains("struct Options {"))
    #expect(!expansion.source.contains("extension Options: nonisolated Record"))
  }

  @Test
  func `Includes stable diagnostic IDs for Expo macro diagnostics and omits them for syntax errors`() throws {
    let source = """
      @ExpoModule
      final class MyModule: Module {
        @JS(.concurrent)
        func load() -> Int { 1 }

        @Record
        enum Wrong { case a }
      }
      """
    let diagnostics = expandMacros(source: source, file: "f.swift", symbols: []).diagnostics
    let byMessage = Dictionary(uniqueKeysWithValues: diagnostics.map { ($0.message, $0) })
    #expect(diagnostics.contains { $0.id == "expomodule-class-not-public" })
    #expect(diagnostics.contains { $0.id == "js-concurrent-requires-async" })
    // Plain `MacroExpansionErrorMessage` has no custom Expo diagnostic ID.
    #expect(byMessage["@Record can only be applied to a struct or class"]?.id == nil)

    let syntaxDiags = expandMacros(source: "struct S {\n  func f( {}\n}\n", file: "f.swift", symbols: []).diagnostics
    #expect(!syntaxDiags.isEmpty)
    #expect(syntaxDiags.allSatisfy { $0.id == nil })
  }
}

@Suite("fix")
struct FixTests {
  private let expander = MacroExpander.default

  @Test
  func `Applies the Fix-Its in place, also those that a macro reports after the first is applied`() throws {
    // `@ViewProps` stops at its first error, so `fix` expands the file again for the next ones.
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @JS(.concurrent)
        func load() -> Int { 1 }
      }

      @ViewProps
      struct Props {
        @Field
        var title: String = ""
        @Field var size: Double = 0
        var onTap: (() -> Void)?
      }

      """
    try withFile(source) { file in
      #expect(ScannerCLI.run(arguments: ["fix", "--dry-run", file], expander: expander) == 0)
      let unchanged = try String(contentsOfFile: file, encoding: .utf8)
      #expect(unchanged == source)

      #expect(ScannerCLI.run(arguments: ["fix", file], expander: expander) == 0)
      let fixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(
        fixed == """
          @ExpoModule
          public final class MyModule: Module {
            @JS(.concurrent)
            func load() async -> Int { 1 }
          }

          @ViewProps
          struct Props {
            var title: String = ""
            var size: Double = 0
            var onTap: () -> Void
          }

          """
      )
      #expect(expandMacros(source: fixed, file: file, symbols: []).diagnostics.isEmpty)
    }
  }

  @Test
  func `Applies the Fix-Its of @Event, @Record, typed throws and .withAsync`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @Event static var onA: () -> Void
        @Event @JS var onB: () -> Void
        @JS @Event var onC: () -> Void
        @Event // The C event
        @JS
        var onD: () -> Void
        @Event var onE: () -> Int
        @Event var onF: () -> Void = {}

        @JS
        func run(_ callback: @escaping (Int) throws(MyError) -> Void) {}

        @JS(.withAsync("loadAsync"))
        func load() async -> Int { 1 }

        @JS(.withAsync("saveAsync"), .concurrent)
        func save() async {}
      }

      @Record
      struct Options {
        @Field var name: String = ""
      }

      """
    try withFile(source) { file in
      #expect(ScannerCLI.run(arguments: ["fix", file], expander: expander) == 0)
      let fixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(
        fixed == """
          @ExpoModule
          public final class MyModule: Module {
            @Event var onA: () -> Void
            @Event var onB: () -> Void
            @Event var onC: () -> Void
            @Event // The C event

            var onD: () -> Void
            @Event var onE: () -> Void
            @Event var onF: () -> Void

            @JS
            func run(_ callback: @escaping (Int) throws -> Void) {}

            @JS
            func load() async -> Int { 1 }

            @JS(.concurrent)
            func save() async {}
          }

          @Record
          struct Options {
            var name: String = ""
          }

          """
      )
      #expect(expandMacros(source: fixed, file: file, symbols: []).diagnostics.isEmpty)
    }
  }

  @Test
  func `Removing @JS after a line comment keeps the property out of the comment`() throws {
    // In a module, `@JavaScriptActor` follows `@JS` and takes over its trivia, so the macro can't
    // tell whether `@JS` is alone on its line. The line break after the comment must stay either way.
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @Event // The A event
        @JS var onA: () -> Void
        @Event // The B event
        @JS
        var onB: () -> Void
      }

      """
    try withFile(source) { file in
      #expect(ScannerCLI.run(arguments: ["fix", file], expander: expander) == 0)
      let fixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(
        fixed == """
          @ExpoModule
          public final class MyModule: Module {
            @Event // The A event
           var onA: () -> Void
            @Event // The B event

            var onB: () -> Void
          }

          """
      )
      #expect(expandMacros(source: fixed, file: file, symbols: []).diagnostics.isEmpty)
    }
  }

  @Test
  func `Removing the initial value of an @Event with accessors leaves no space after them`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @Event var onA: (Int) -> Void = { _ in } { didSet {} }
      }

      """
    try withFile(source) { file in
      #expect(ScannerCLI.run(arguments: ["fix", file], expander: expander) == 0)
      let fixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(fixed.contains("  @Event var onA: (Int) -> Void { didSet {} }\n"))
    }
  }

  @Test
  func `With a symbol, applies only the Fix-Its inside its declaration`() throws {
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @JS(.concurrent)
        func load() -> Int { 1 }

        @JS(.concurrent)
        func save() {}
      }

      """
    try withFile(source) { file in
      #expect(ScannerCLI.run(arguments: ["fix", "--symbol", "MyModule.save", file], expander: expander) == 0)
      let fixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(fixed.contains("func load() -> Int { 1 }"))
      #expect(fixed.contains("func save() async {}"))
    }
  }

  @Test
  func `Edits only the declaration with the diagnostic, also when one with the same text follows closely`() throws {
    // `@ExpoModule` adds attributes to `a`, so the position that the macro system maps from the
    // declaration that `@Event` or `@JS` gets is past the declaration and in the next one.
    let source = """
      @ExpoModule
      public final class MyModule: Module {
        @Event(.inline) let a: F; struct S { let a: F }
        @JS(.concurrent) func b() {}; func b() {}
      }

      """
    try withFile(source) { file in
      #expect(ScannerCLI.run(arguments: ["fix", file], expander: expander) == 0)
      let fixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(fixed.contains("@Event(.inline) var a: F; struct S { let a: F }"))
      #expect(fixed.contains("@JS(.concurrent) func b() async {}; func b() {}"))
    }
  }

  @Test
  func `Applies the Fix-Its of warnings, and with --only-errors only those of errors`() throws {
    let source = """
      @ExpoModule
      final class MyModule: Module {
        @JS(.concurrent)
        func load() -> Int { 1 }
      }

      """
    try withFile(source) { file in
      #expect(ScannerCLI.run(arguments: ["fix", "--only-errors", file], expander: expander) == 0)
      let errorsFixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(errorsFixed.contains("\nfinal class MyModule: Module {"))
      #expect(errorsFixed.contains("func load() async -> Int { 1 }"))

      #expect(ScannerCLI.run(arguments: ["fix", file], expander: expander) == 0)
      let allFixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(allFixed.contains("\npublic final class MyModule: Module {"))
    }
  }

  @Test
  func `Applies Fix-Its on @ExpoModulesCore-qualified attributes cleanly`() throws {
    let source = """
      @ExpoModulesCore.ExpoModule
      final class MyModule: Module {
        @ExpoModulesCore.Event @ExpoModulesCore.JS var onB: () -> Void

        @ExpoModulesCore.JS(.concurrent)
        func load() -> Int { 1 }

        @ExpoModulesCore.JS(.withAsync("saveAsync"))
        func save() async {}
      }

      @ExpoModulesCore.Record
      struct Options {
        @ExpoModulesCore.Field var name: String = ""
      }

      @ExpoModulesCore.JSClass
      public final class Store: SharedObject {}

      """
    try withFile(source) { file in
      #expect(ScannerCLI.run(arguments: ["fix", file], expander: expander) == 0)
      let fixed = try String(contentsOfFile: file, encoding: .utf8)
      #expect(
        fixed == """
          @ExpoModulesCore.ExpoModule
          public final class MyModule: Module {
            @ExpoModulesCore.Event var onB: () -> Void

            @ExpoModulesCore.JS(.concurrent)
            func load() async -> Int { 1 }

            @ExpoModulesCore.JS
            func save() async {}
          }

          @ExpoModulesCore.Record
          struct Options {
            var name: String = ""
          }

          @ExpoModulesCore.SharedObject
          public final class Store: SharedObject {}

          """
      )
      #expect(expandMacros(source: fixed, file: file, symbols: []).diagnostics.isEmpty)
    }
  }

  @Test
  func `Preserves cross-file ExpandHints across later fix passes`() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "macros-fix-hints-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

    let baseFile = root.appendingPathComponent("Shape.swift")
    try """
    @JSClass
    open class Shape {
      @JS
      init() {}
    }

    """.write(to: baseFile, atomically: true, encoding: .utf8)

    let subFile = root.appendingPathComponent("Circle.swift")
    try """
    @JSClass
    final class Circle: Shape {
      @JS(.concurrent)
      func area() -> Double { 1 }
    }

    """.write(to: subFile, atomically: true, encoding: .utf8)

    var circleHintsPerPass: [Bool] = []
    let spyExpander = MacroExpander(
      attributeNames: Set(ProvidedMacro.all.map(\.name)),
      expand: { source, file, symbols in
        if file.hasSuffix("Circle.swift") {
          circleHintsPerPass.append(ExpandHints.current?.jsSubclassNames.contains("Circle") == true)
        }
        return expandMacros(source: source, file: file, symbols: symbols)
      },
      expandTree: { tree, file, symbols in
        if file.hasSuffix("Circle.swift") {
          circleHintsPerPass.append(ExpandHints.current?.jsSubclassNames.contains("Circle") == true)
        }
        return expandMacros(tree: tree, file: file, symbols: symbols)
      }
    )

    #expect(ScannerCLI.run(arguments: ["fix", root.path], expander: spyExpander) == 0)
    // Pass 1 ran in `expandSources` and Pass 2 ran in `fixSource`; both must see `Circle` as a subclass.
    #expect(circleHintsPerPass.count == 2)
    #expect(circleHintsPerPass == [true, true])

    let fixedSub = try String(contentsOf: subFile, encoding: .utf8)
    #expect(fixedSub.contains("public final class Circle: Shape {"))
    #expect(fixedSub.contains("func area() async -> Double { 1 }"))
  }

  @Test
  func `Preserves skipped plain-class ExpandHints across fix passes and respects same-line --symbol`() throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "macros-fix-plain-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

    try "@JSClass\nopen class Shape {\n  @JS init() {}\n}\n".write(
      to: root.appendingPathComponent("Shape.swift"),
      atomically: true,
      encoding: .utf8
    )
    try "open class PlainBridge: Shape {}\n".write(
      to: root.appendingPathComponent("PlainBridge.swift"),
      atomically: true,
      encoding: .utf8
    )
    let subFile = root.appendingPathComponent("Circle.swift")
    try """
    @JSClass
    final class Circle: PlainBridge {
      @JS(.concurrent) func first() {}; @JS(.concurrent) func second() {}
    }

    """.write(to: subFile, atomically: true, encoding: .utf8)

    var circleHintsPerPass: [Bool] = []
    let spyExpander = MacroExpander(
      attributeNames: Set(ProvidedMacro.all.map(\.name)),
      expand: { source, file, symbols in
        if file.hasSuffix("Circle.swift") {
          circleHintsPerPass.append(ExpandHints.current?.jsSubclassNames.contains("Circle") == true)
        }
        return expandMacros(source: source, file: file, symbols: symbols)
      },
      expandTree: { tree, file, symbols in
        if file.hasSuffix("Circle.swift") {
          circleHintsPerPass.append(ExpandHints.current?.jsSubclassNames.contains("Circle") == true)
        }
        return expandMacros(tree: tree, file: file, symbols: symbols)
      }
    )

    #expect(ScannerCLI.run(arguments: ["fix", "--symbol", "Circle.second", root.path], expander: spyExpander) == 0)
    #expect(circleHintsPerPass == [true, true])

    let fixedSub = try String(contentsOf: subFile, encoding: .utf8)
    #expect(fixedSub.contains("@JS(.concurrent) func first() {}; @JS(.concurrent) func second() async {}"))
  }

  private func withFile(_ source: String, _ body: (_ file: String) throws -> Void) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "macros-fix-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("MyModule.swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    try body(file.path)
  }
}

extension Array {
  /// The only element, or `nil` when there is not exactly one.
  fileprivate var only: Element? {
    count == 1 ? first : nil
  }
}
