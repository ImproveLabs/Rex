import Foundation
import SwiftParser
import Testing

@testable import ExpoModulesCLI

/// Parses a source string and returns the exported surface the visitor extracts. The file name is
/// fixed so any per-type `file` field is stable across runs.
private func surface(_ source: String) -> SurfaceVisitor {
  let tree = Parser.parse(source: source)
  let visitor = SurfaceVisitor(file: "Test.swift", tree: tree)
  visitor.walk(tree)
  return visitor
}

@Suite("Exports surface: modules")
struct ModuleSurfaceTests {
  @Test
  func `Extracts a module's @JS functions with names, params, and effects`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule("Greeter")
        final class GreeterModule {
          @JS
          func greet(name: String, loud: Bool = false) -> String { "" }

          @JS("doWork")
          func performWork() async throws {}

          // Not exported: no @JS.
          func helper() {}
        }
        """
      ).modules.first
    )

    #expect(module.name == "GreeterModule")
    #expect(module.jsName == "Greeter")
    #expect(module.functions.map(\.name) == ["greet", "performWork"])

    let greet = try #require(module.functions.first { $0.name == "greet" })
    #expect(greet.jsName == "greet")
    #expect(greet.returns == .primitive(name: "String", jsType: .string))
    #expect(greet.isAsync == false)
    #expect(greet.isThrowing == false)
    #expect(greet.parameters.map(\.name) == ["name", "loud"])
    #expect(
      greet.parameters.map(\.type) == [
        .primitive(name: "String", jsType: .string), .primitive(name: "Bool", jsType: .boolean),
      ]
    )
    // A defaulted parameter is omittable, so it's reported optional.
    #expect(greet.parameters.map(\.isOptional) == [false, true])

    let work = try #require(module.functions.first { $0.name == "performWork" })
    // The @JS("doWork") override becomes the JS name; the Swift name is kept separately.
    #expect(work.jsName == "doWork")
    #expect(work.isAsync == true)
    #expect(work.isThrowing == true)
    // A Void return is dropped to nil.
    #expect(work.returns == nil)
  }

  @Test
  func `Leaves the runtime parameter out of @JS functions and initializers`() throws {
    let visitor = surface(
      """
      @ExpoModule
      final class HostModule {
        @JS
        func install(_ name: String, in runtime: borrowing JavaScriptRuntime) {}
      }

      @SharedObject
      final class Cache: SharedObject {
        @JS
        init(name: String, runtime: borrowing ExpoModulesJSI.JavaScriptRuntime) {}
      }
      """
    )
    let install = try #require(visitor.modules.first?.functions.first)
    #expect(install.parameters.map(\.name) == ["name"])
    let cache = try #require(visitor.sharedObjects.first)
    #expect(cache.initializer?.parameters.map(\.name) == ["name"])
  }

  @Test
  func `Leaves out an optional runtime parameter, and keeps one whose type has attributes like the macros`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class HostModule {
          @JS
          func install(in runtime: borrowing JavaScriptRuntime?) {}

          @JS
          func observe(_ value: @Sendable JavaScriptRuntime) {}
        }
        """
      ).modules.first
    )
    let install = try #require(module.functions.first { $0.name == "install" })
    #expect(install.parameters.isEmpty)
    let observe = try #require(module.functions.first { $0.name == "observe" })
    #expect(observe.parameters.map(\.name) == ["value"])
  }

  @Test
  func `A @JS(.withAsync) function also exports its promise-returning variant`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class FileModule {
          @JS("textSync", .withAsync("text"))
          func text(path: String) throws -> String { "" }

          @JS("writeSync", [.withAsync("write")])
          func write(path: String) {}

          // The macro reports `.withAsync` on an async function and binds no variant.
          @JS(.withAsync("loadAsync"))
          func load() async {}
        }
        """
      ).modules.first
    )

    #expect(module.functions.map(\.jsName) == ["textSync", "text", "writeSync", "write", "load"])
    #expect(module.functions.map(\.name) == ["text", "text", "write", "write", "load"])
    #expect(module.functions.map(\.isAsync) == [false, true, false, true, true])

    // The variant keeps the function's signature, so the promise resolves to its return value.
    let text = module.functions[1]
    #expect(text.isThrowing == true)
    #expect(text.returns == .primitive(name: "String", jsType: .string))
    #expect(text.parameters.map(\.name) == ["path"])
  }

  @Test
  func `A name written as a raw string or with an escape sequence is the value of the literal`() throws {
    let visitor = surface(
      ##"""
      @ExpoModule(#"My"Module"#)
      final class FileModule {
        @JS(#"read"File"#, .withAsync("read\u{41}sync"))
        func read() -> Int { 0 }

        @JS("t\u{61}g")
        var tag: String { "" }

        @JS("a\(b)")
        func interpolated() {}
      }
      """##
    )
    let module = try #require(visitor.modules.first)

    #expect(module.jsName == #"My"Module"#)
    // An interpolated name isn't read, so the member keeps its Swift name, as in the macro.
    #expect(module.functions.map(\.jsName) == [#"read"File"#, "readAsync", "interpolated"])
    #expect(module.properties.map(\.jsName) == ["tag"])
  }

  @Test
  func `A @JS(symbol:) member exports the symbol it binds under`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class FileModule {
          @JS(symbol: .iterator)
          func makeIterator() -> JavaScriptObject { fatalError() }

          @JS(symbol: "app.id", .withAsync("idAsync"))
          func id() -> String { "" }

          @JS(symbol: .toStringTag)
          var tag: String { "Files" }

          @JS(symbol: "app.\\(name)")
          func invalid() {}

          @JS(symbol: Keys.iterator)
          func constant() {}

          @JS(symbol: JavaScriptSymbol.WellKnown.asyncIterator)
          func qualified() {}

          @JS(symbol: "app.\\u{69}d")
          func escaped() {}

          @JS(symbol: #"app."id""#)
          func raw() {}
        }
        """
      ).modules.first
    )

    // A member bound under a symbol has no JS name.
    #expect(module.functions.map(\.jsName) == [nil, nil, "idAsync", "invalid", "constant", nil, nil, nil])
    #expect(
      module.functions.map(\.symbol) == [
        ExportedSymbol(kind: .wellKnown, name: "iterator"),
        ExportedSymbol(kind: .registered, name: "app.id"),
        // The `.withAsync` variant binds under its own name.
        nil,
        // The macro reports a `symbol:` argument it can't read, also a constant of another type.
        nil,
        nil,
        ExportedSymbol(kind: .wellKnown, name: "asyncIterator"),
        // A registry key is the value of the literal.
        ExportedSymbol(kind: .registered, name: "app.id"),
        ExportedSymbol(kind: .registered, name: #"app."id""#),
      ]
    )
    #expect(module.properties.map(\.jsName) == [nil])
    #expect(module.properties.map(\.symbol) == [ExportedSymbol(kind: .wellKnown, name: "toStringTag")])
  }

  @Test
  func `Tuple type aliases in a module or shared object body resolve in @JS members and name the type`() throws {
    let visitor = surface(
      """
      @ExpoModule
      final class SpansModule {
        typealias Span = (start: Int, end: Int)
        typealias Spans = [Self.Span]
        typealias Identifier = String

        @JS
        func merge(_ spans: Spans, id: Identifier) -> Span? { nil }
      }

      @SharedObject
      final class Canvas: SharedObject {
        typealias Size = (Double, Double)

        @JS
        init(size: Size) {}

        @JS
        var size: Size = (0, 0)
      }
      """
    )
    let span = TypeNode.object(
      properties: [
        TypeNodeProperty(name: "start", type: .primitive(name: "Int", jsType: .number)),
        TypeNodeProperty(name: "end", type: .primitive(name: "Int", jsType: .number)),
      ],
      name: "SpansModule.Span"
    )
    let merge = try #require(visitor.modules.first?.functions.first)
    #expect(merge.parameters.map(\.type) == [.array(element: span), .ref(name: "Identifier")])
    #expect(merge.returns == .optional(wrapped: span))

    let size = TypeNode.tuple(
      elements: [.primitive(name: "Double", jsType: .number), .primitive(name: "Double", jsType: .number)],
      name: "Canvas.Size"
    )
    let canvas = try #require(visitor.sharedObjects.first)
    #expect(canvas.initializer?.parameters.map(\.type) == [size])
    #expect(canvas.properties.map(\.type) == [size])
  }

  @Test
  func `Cyclic type aliases are left as refs without exponential expansion while acyclic aliases still resolve`() throws
  {
    let visitor = surface(
      """
      @ExpoModule
      final class CyclicModule {
        typealias A = (B, B)
        typealias B = (A, A)
        typealias Loop = (Loop, Int)
        typealias Dependent = (A, Int)
        typealias GenA = Array<GenB>
        typealias GenB = (GenA, GenA)
        typealias Pair = (Int, Int)
        typealias Pairs = Array<Pair>

        @JS
        func use(_ a: A, _ loop: Loop, _ dep: Dependent, _ gen: GenA, _ pairs: Pairs) {}
      }
      """
    )
    let use = try #require(visitor.modules.first?.functions.first)
    let pair = TypeNode.tuple(
      elements: [.primitive(name: "Int", jsType: .number), .primitive(name: "Int", jsType: .number)],
      name: "CyclicModule.Pair"
    )
    #expect(
      use.parameters.map(\.type) == [
        .ref(name: "A"),
        .ref(name: "Loop"),
        .ref(name: "Dependent"),
        .ref(name: "GenA"),
        .array(element: pair),
      ]
    )
  }

  @Test
  func `Reports closure parameters of a @JS function as function types`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class LoaderModule {
          @JS
          func load(fetch: @escaping @Sendable (Point) async throws -> Size, onDone: ((Bool) -> Void)?) {}
        }
        """
      ).modules.first
    )

    let load = try #require(module.functions.first)
    #expect(
      load.parameters.map(\.type) == [
        .function(parameters: [.ref(name: "Point")], returns: .ref(name: "Size"), isAsync: true, isThrowing: true),
        .optional(
          wrapped: .function(
            parameters: [.primitive(name: "Bool", jsType: .boolean)],
            returns: nil,
            isAsync: false,
            isThrowing: false
          )
        ),
      ]
    )
    #expect(load.parameters.map(\.isOptional) == [false, true])
  }

  @Test
  func `Extracts @JS properties with type and settability`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class M {
          @JS var counter = 0
          @JS var status: String { "ok" }
          @JS let id: String
          @JS var name: String {
            get { "" }
            set {}
          }
          @JS var observed: Int = 0 {
            didSet {}
          }
          @JS lazy var config: String = load()
          @JS lazy var limit: Int = 0 {
            didSet {}
          }
          @JS(.cached) var cacheDir: String { "" }
          @JS(.cached) var title: String {
            get { "" }
            set {}
          }
          @JS var untyped = load()
        }
        """
      ).modules.first
    )

    let byName = Dictionary(uniqueKeysWithValues: module.properties.map { ($0.name, $0) })

    // Stored var: typed from its literal default, settable.
    #expect(byName["counter"]?.type == .primitive(name: "Int", jsType: .number))
    #expect(byName["counter"]?.isSettable == true)
    // Getter-only computed var: read-only.
    #expect(byName["status"]?.type == .primitive(name: "String", jsType: .string))
    #expect(byName["status"]?.isSettable == false)
    // let: never settable.
    #expect(byName["id"]?.isSettable == false)
    // Computed var with an explicit set: settable.
    #expect(byName["name"]?.isSettable == true)
    // Observed stored var (`didSet`): still backed by storage, so settable.
    #expect(byName["observed"]?.isSettable == true)
    // Lazy var: bound getter-only, so read-only.
    #expect(byName["config"]?.isSettable == false)
    // Lazy var with an observer: still read-only.
    #expect(byName["limit"]?.isSettable == false)
    // `.cached` getter-only computed var: read-only.
    #expect(byName["cacheDir"]?.isSettable == false)
    // `.cached` with a setter, which the macro reports: bound getter-only, so read-only.
    #expect(byName["title"]?.isSettable == false)
    // Untyped var: bound getter-only because there is no static type to decode incoming JS values.
    #expect(byName["untyped"]?.type == nil)
    #expect(byName["untyped"]?.isSettable == false)
  }

  @Test
  func `Skips static @JS members on @ExpoModule and generic @JS functions and initializers`() throws {
    let scanned = surface(
      """
      @ExpoModule
      final class M {
        @JS static func staticFn() {}
        @JS class var classProp: Int { 1 }
        @JS func genericFn<T>(_ x: T) -> T { x }
        @JS func validFn() -> Swift.Void {}
      }

      @SharedObject
      final class S: SharedObject {
        @JS init<T>(_ x: T) {}
        @JS func genericMethod<T>(_ x: T) {}
        @JS static func factory() -> Int { 1 }
        @JS func instanceMethod() {}
      }
      """
    )
    let module = try #require(scanned.modules.first)
    #expect(module.functions.map(\.name) == ["validFn"])
    #expect(module.functions.first?.returns == nil)
    #expect(module.properties.isEmpty)

    let shared = try #require(scanned.sharedObjects.first)
    #expect(shared.initializer == nil)
    #expect(shared.functions.map(\.name) == ["factory", "instanceMethod"])
    #expect(shared.functions.map(\.isStatic) == [true, false])
  }

  @Test
  func `Skips @JS properties with async getters`() throws {
    let scanned = surface(
      """
      @ExpoModule
      final class M {
        @JS var asyncProp: String { get async { "ok" } }
        @JS var asyncThrowingProp: Int { get async throws { 1 } }
        @JS var syncThrowingProp: Int { get throws { 2 } }
      }

      @SharedObject
      final class S: SharedObject {
        @JS var asyncProp: Int { get async { 0 } }
        @JS var syncProp: Int { 1 }
      }

      @JSClass
      final class C {
        @JS var asyncProp: Int { get async { 0 } }
        @JS var syncProp: Int { 1 }
      }
      """
    )
    #expect(try #require(scanned.modules.first).properties.map(\.name) == ["syncThrowingProp"])
    #expect(try #require(scanned.sharedObjects.first).properties.map(\.name) == ["syncProp"])
    #expect(try #require(scanned.classes.first).properties.map(\.name) == ["syncProp"])
  }

  @Test
  func `Resolves a module's jsName: explicit override, else the class name`() {
    #expect(surface("@ExpoModule\nfinal class Plain {}").modules.first?.jsName == "Plain")
    #expect(surface("@ExpoModule(\"JS\")\nfinal class Renamed {}").modules.first?.jsName == "JS")
  }

  @Test
  func `Lists a module's classes in source order, keeping qualified names`() {
    let module = surface(
      """
      @ExpoModule("Store", classes: [Database.self, Outer.Statement.self], views: [StoreView.self])
      final class StoreModule {}
      """
    ).modules.first
    // The JS names stay empty until the surface's refs are resolved.
    #expect(
      module?.classes == [
        ExportedClass(name: "Database", jsName: nil), ExportedClass(name: "Outer.Statement", jsName: nil),
      ]
    )
  }

  @Test
  func `A module without a classes argument lists no classes`() {
    #expect(surface("@ExpoModule\nfinal class Plain {}").modules.first?.classes == [])
  }
}

@Suite("Exports surface: shared objects")
struct SharedObjectSurfaceTests {
  @Test
  func `Reports a shared object's lazy property as read-only`() throws {
    let shared = try #require(
      surface(
        """
        @SharedObject
        final class Cache: SharedObject {
          @JS
          lazy var size: Int = computeSize()
        }
        """
      ).sharedObjects.first
    )

    #expect(shared.properties.map(\.name) == ["size"])
    #expect(shared.properties.first?.isSettable == false)
    #expect(shared.properties.first?.isStatic == false)
  }

  @Test
  func `Extracts a shared object's constructor, functions, and properties`() throws {
    let shared = try #require(
      surface(
        """
        @SharedObject
        final class Cache: SharedObject {
          @JS
          init(name: String, size: Int?) {}

          @JS
          func clear() {}

          @JS
          let id: String
        }
        """
      ).sharedObjects.first
    )

    #expect(shared.name == "Cache")
    #expect(shared.jsName == "Cache")
    #expect(shared.initializer?.parameters.map(\.name) == ["name", "size"])
    // An optional-typed parameter is omittable.
    #expect(shared.initializer?.parameters.map(\.isOptional) == [false, true])
    #expect(shared.functions.map(\.name) == ["clear"])
    #expect(shared.properties.map(\.name) == ["id"])
    #expect(shared.properties.first?.isSettable == false)
  }

  @Test
  func `Reports a nil constructor when there's no @JS init`() throws {
    let shared = try #require(
      surface(
        """
        @SharedObject
        final class Cache: SharedObject {
          @JS func clear() {}
        }
        """
      ).sharedObjects.first
    )
    #expect(shared.initializer == nil)
  }

  @Test
  func `Skips failable and async @JS initializers`() throws {
    let result = surface(
      """
      @JSClass
      final class Failable {
        @JS init?(raw: String) {}
      }

      @JSClass
      final class AsyncInit {
        @JS init(url: String) async {}
      }
      """
    )
    #expect(result.classes.count == 2)
    #expect(result.classes[0].initializer == nil)
    #expect(result.classes[1].initializer == nil)
  }

  @Test
  func `Reports the SharedRef superclass with its native type and nativeRefType`() throws {
    let visitor = surface(
      """
      @SharedObject
      final class ImageRef: SharedRef<UIImage> {
        override var nativeRefType: String { "image" }
      }

      @SharedObject
      final class StringRef: ExpoModulesCore.SharedRef<String> {
        override var nativeRefType: String {
          get { return "string" }
        }
      }
      """
    )

    #expect(
      visitor.sharedObjects.map(\.sharedRef) == [
        ExportedSharedRef(native: .ref(name: "UIImage"), nativeRefType: "image"),
        ExportedSharedRef(native: .primitive(name: "String", jsType: .string), nativeRefType: "string"),
      ]
    )
  }

  @Test
  func `Reports core's default nativeRefType when there's no override, and none for an unreadable one`() throws {
    let visitor = surface(
      """
      @SharedObject
      final class Plain: SharedRef<Data> {}

      @SharedObject
      final class Computed: SharedRef<Data> {
        override var nativeRefType: String { prefix + "data" }
      }
      """
    )

    #expect(visitor.sharedObjects.map(\.sharedRef?.nativeRefType) == ["unknown", nil])
    #expect(visitor.sharedObjects.allSatisfy { $0.sharedRef?.native == .ref(name: "Data") })
  }

  @Test
  func `Reports no SharedRef for a SharedObject or an indirect subclass`() throws {
    let visitor = surface(
      """
      @SharedObject
      final class Cache: SharedObject {}

      @SharedObject
      final class Thumbnail: ImageRef {}
      """
    )

    #expect(visitor.sharedObjects.map(\.sharedRef) == [nil, nil])
  }
  @Test
  func `Reports @JS members written in JavaScript from their signatures`() throws {
    let shared = try #require(
      surface(
        """
        @SharedObject
        final class Playlist: SharedObject {
          @JS
          func format(separator: String) -> String {
            #script("return this.titles.join(separator);")
          }

          @JS
          var tag: String { #script("return 'Playlist';") }

          @JS
          var volume: Double {
            get { #script("return this._volume ?? 1;") }
            set { #script("this._volume = newValue;") }
          }

          @JS
          static func make() -> Playlist {
            #script("return new this();")
          }
        }
        """
      ).sharedObjects.first
    )
    #expect(shared.functions.map(\.name) == ["format", "make"])
    #expect(shared.functions.map(\.isStatic) == [false, true])
    let format = try #require(shared.functions.first)
    #expect(format.parameters.map(\.name) == ["separator"])
    #expect(format.returns == .primitive(name: "String", jsType: .string))
    // A getter written in JavaScript is read-only, and a property with a setter written in JavaScript is
    // settable, as the class macro binds them.
    #expect(shared.properties.map(\.name) == ["tag", "volume"])
    #expect(shared.properties.map(\.isSettable) == [false, true])
  }
}

@Suite("Exports surface: JavaScript classes")
struct JSClassSurfaceTests {
  @Test
  func `Reports a @JSClass class in classes, and a class with both macros as a shared object`() throws {
    let visitor = surface(
      """
      @JSClass("Point2D")
      public final class Point {
        @JS
        init(x: Double, y: Double) {}

        @JS
        func length() -> Double { 0 }

        @JS
        static var origin: Point { Point(x: 0, y: 0) }
      }

      @JSClass
      @SharedObject
      final class Both: SharedObject {}

      @JSClass
      struct NotAClass {}
      """
    )

    #expect(visitor.classes.map(\.name) == ["Point"])
    let point = try #require(visitor.classes.first)
    #expect(point.jsName == "Point2D")
    #expect(point.accessLevel == "public")
    #expect(point.initializer?.parameters.map(\.name) == ["x", "y"])
    #expect(point.functions.map(\.jsName) == ["length"])
    #expect(point.properties.map(\.name) == ["origin"])
    #expect(point.properties.first?.isStatic == true)
    #expect(point.sharedRef == nil)
    // `@SharedObject` reports a class with both macros, as the macros do.
    #expect(visitor.sharedObjects.map(\.name) == ["Both"])
  }
}

@Suite("Exports surface: records")
struct RecordSurfaceTests {
  @Test
  func `Extracts record properties, excluding non-stored and non-eligible ones`() throws {
    let record = try #require(
      surface(
        """
        @Record
        struct Options {
          var name: String
          var retries: Int = 3
          var note: String?
          private var secret: Int = 0
          static var shared: Int = 0
          var computed: Int { 1 }
        }
        """
      ).records.first
    )

    #expect(record.name == "Options")
    // private, static, and computed properties are excluded.
    #expect(record.properties.map(\.name) == ["name", "retries", "note"])

    let byName = Dictionary(uniqueKeysWithValues: record.properties.map { ($0.name, $0) })
    // A property is required only when it has no default and isn't optional.
    #expect(byName["name"]?.isOptional == false)
    #expect(byName["name"]?.defaultValue == nil)
    #expect(byName["name"]?.isRequired == true)
    // A defaulted property is not required.
    #expect(byName["retries"]?.defaultValue == "3")
    #expect(byName["retries"]?.isOptional == false)
    #expect(byName["retries"]?.isRequired == false)
    // An optional property is not required (decodes to nil when omitted), even with no written default.
    #expect(byName["note"]?.isOptional == true)
    #expect(byName["note"]?.defaultValue == nil)
    #expect(byName["note"]?.isRequired == false)
  }

  @Test
  func `A parenthesized optional is optional, like the macros read it`() throws {
    let surface = surface(
      """
      @Record
      struct Options {
        var count: (Int?)
        var limit: ((Int)?)
      }

      @ExpoModule
      final class Counter: Module {
        @JS
        func set(_ count: (Int?)) {}
      }
      """
    )
    let record = try #require(surface.records.first)
    // Swift treats `(Int?)` as `Int?`, so the property defaults to nil and JS may leave it out.
    #expect(record.properties.map(\.isOptional) == [true, true])
    #expect(record.properties.map(\.isRequired) == [false, false])

    let function = try #require(surface.modules.first?.functions.first)
    #expect(function.parameters.map(\.isOptional) == [true])
  }

  @Test
  func `Includes stored properties with property observers while excluding computed ones`() throws {
    let record = try #require(
      surface(
        """
        @Record
        struct Options {
          var observed: Int = 0 {
            didSet {}
          }
          var watched: String {
            willSet {}
          }
          var computed: Int {
            get { 1 }
            set {}
          }
        }
        """
      ).records.first
    )

    #expect(record.properties.map(\.name) == ["observed", "watched"])
  }
}

@Suite("Exports surface: enums")
struct EnumSurfaceTests {
  @Test
  func `Extracts an Enumerable enum's raw type and cases`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Status: String, Enumerable {
          case active = "active"
          case idle
        }
        """
      ).enums.first
    )

    #expect(enumeration.name == "Status")
    #expect(enumeration.rawType == .primitive(name: "String", jsType: .string))
    #expect(enumeration.cases.map(\.name) == ["active", "idle"])
    // A String raw value is reported decoded: the value, not its source spelling. A case with no
    // written value takes the case's own name.
    #expect(enumeration.cases.map(\.rawValue) == ["active", "idle"])
  }

  @Test
  func `Reports an Int-backed enum and its written raw values`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Priority: Int, Enumerable {
          case low = 1
          case high = 2
        }
        """
      ).enums.first
    )

    #expect(enumeration.rawType == .primitive(name: "Int", jsType: .number))
    #expect(enumeration.cases.map(\.rawValue) == ["1", "2"])
  }

  @Test
  func `Reports a bare Enumerable conformance with no raw type`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Mode: Enumerable {
          case on
          case off
        }
        """
      ).enums.first
    )

    // Nothing precedes the conformance, so there's no raw type to report.
    #expect(enumeration.rawType == nil)
    #expect(enumeration.cases.map(\.name) == ["on", "off"])
  }

  @Test
  func `Accepts a qualified Enumerable spelling`() {
    let visitor = surface(
      """
      enum Status: String, ExpoModulesCore.Enumerable {
        case active
      }
      """
    )
    #expect(visitor.enums.map(\.name) == ["Status"])
  }

  @Test
  func `Ignores an enum that doesn't conform to Enumerable`() {
    let visitor = surface(
      """
      enum Plain: String {
        case a
      }
      enum Bare {
        case b
      }
      """
    )
    // A raw value alone doesn't make an enum convertible: core keys on the conformance.
    #expect(visitor.enums.isEmpty)
  }

  @Test
  func `Reports a nested Enumerable enum under its qualified name`() {
    let visitor = surface(
      """
      @ExpoModule
      final class M {
        enum Status: String, Enumerable {
          case active
        }
      }
      """
    )
    #expect(visitor.enums.map(\.name) == ["M.Status"])
    #expect(visitor.enums.first?.cases.map(\.name) == ["active"])
    #expect(visitor.enums.first?.cases.map(\.rawValue) == ["active"])
  }

  @Test
  func `Skips cases carrying associated values`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Mixed: Enumerable {
          case plain
          case payload(Int)
        }
        """
      ).enums.first
    )

    // An associated value has no raw value, so it can't cross the boundary as one.
    #expect(enumeration.cases.map(\.name) == ["plain"])
  }

  @Test
  func `Reports no raw type when a protocol precedes the conformance`() {
    let visitor = surface(
      """
      enum A: Codable, Enumerable { case a }
      enum B: CaseIterable, Enumerable { case b }
      enum C: Sendable, Enumerable { case c }
      """
    )

    // All three are legal raw-value-less enums: a protocol written first is not a raw type, and
    // reporting one would have a generator emit the enum as a `Codable`-typed value.
    #expect(visitor.enums.map(\.name) == ["A", "B", "C"])
    #expect(visitor.enums.allSatisfy { $0.rawType == nil })
  }

  @Test
  func `Reports only the raw values a case writes, not Swift's implicit continuation`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Continued: Int, Enumerable {
          case a = 1
          case b
          case c = 10
          case d
        }
        """
      ).enums.first
    )

    // `b` is 2 and `d` is 11, each continuing from the preceding explicit value, written or derived.
    // One unreadable expression would corrupt every case after it, so Int is never derived and the
    // consumer applies the continuation rule. Only String, which has no carry, is filled in.
    #expect(enumeration.cases.map(\.rawValue) == ["1", nil, "10", nil])
  }

  @Test
  func `Derives a String raw value for every case that writes none`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Status: String, Enumerable {
          case playing
          case paused
          case stopped = "halted"
        }
        """
      ).enums.first
    )

    // The invariant a consumer relies on: a String-backed enum reports a raw value on *every* case,
    // so there is nothing left to derive on the other side of the boundary.
    #expect(enumeration.cases.map(\.rawValue) == ["playing", "paused", "halted"])
  }

  @Test
  func `Derives String raw values through a qualified raw type`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Status: Swift.String, Enumerable {
          case active
        }
        """
      ).enums.first
    )

    // `Swift.String` is a legal raw type that parses as a `.ref` rather than a `.primitive`; the
    // invariant has to hold for it too.
    #expect(enumeration.cases.map(\.rawValue) == ["active"])
  }

  @Test
  func `Falls back to the derived name for an interpolated raw value`() throws {
    let enumeration = try #require(
      surface(
        #"""
        enum Status: String, Enumerable {
          case a = "x\(y)"
          case b = "plain"
        }
        """#
      ).enums.first
    )

    // An interpolated literal isn't a legal raw value, and its source text isn't the value, so it's
    // not passed through. Reporting the derived name keeps the String invariant intact.
    #expect(enumeration.cases.map(\.rawValue) == ["a", "plain"])
  }

  @Test
  func `Decodes raw string literals and escape sequences in raw values and nativeRefType`() throws {
    let scanned = surface(
      #"""
      enum Status: String, Enumerable {
        case a = #"C:\path"#
        case b = "tab\there"
      }

      @SharedObject
      final class EscapedRef: SharedRef<String> {
        override var nativeRefType: String { #"ns\type"# }
      }

      @SharedObject
      final class UnescapedRef: SharedRef<String> {
        override var nativeRefType: String { "line\nref" }
      }
      """#
    )
    let enumeration = try #require(scanned.enums.first)
    #expect(enumeration.cases.map(\.rawValue) == [#"C:\path"#, "tab\there"])
    #expect(scanned.sharedObjects.map(\.sharedRef?.nativeRefType) == [#"ns\type"#, "line\nref"])
  }

  @Test
  func `Reports an integer raw value as written, not decoded`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Priority: Int, Enumerable {
          case low = 1
          case shifted = 1 << 3
        }
        """
      ).enums.first
    )

    // An integer raw value may be any literal expression, so it stays source text: the scanner can't
    // evaluate `1 << 3`, and reporting it verbatim is the honest answer.
    #expect(enumeration.cases.map(\.rawValue) == ["1", "1 << 3"])
  }

  @Test
  func `Leaves a raw value alone when the enum has no String raw type`() throws {
    let ints = try #require(
      surface("enum P: Int, Enumerable { case low = 1\n case high }").enums.first
    )
    let bare = try #require(
      surface("enum M: Enumerable { case on }").enums.first
    )

    // Nothing to derive without a String raw type: an Int case carries the continuation rule, and a
    // raw-value-less enum has no raw values at all.
    #expect(ints.cases.map(\.rawValue) == ["1", nil])
    #expect(bare.cases.map(\.rawValue) == [nil])
  }

  @Test
  func `Reports each case of a multi-case declaration`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Status: String, Enumerable {
          case active, idle
        }
        """
      ).enums.first
    )

    #expect(enumeration.cases.map(\.name) == ["active", "idle"])
  }
}

@Suite("Exports surface: unions")
struct UnionSurfaceTests {
  @Test
  func `Extracts a union's members in declaration order`() throws {
    let union = try #require(
      surface(
        """
        @Union
        enum Source {
          case text(String)
          case count(Int)
          case options(SourceOptions)
        }
        """
      ).unions.first
    )

    #expect(union.name == "Source")
    #expect(union.members.map(\.name) == ["text", "count", "options"])
    #expect(
      union.members.map(\.type) == [
        .primitive(name: "String", jsType: .string),
        .primitive(name: "Int", jsType: .number),
        .ref(name: "SourceOptions"),
      ]
    )
  }

  @Test
  func `Keeps declaration order, which decides which overlapping payload wins`() throws {
    let union = try #require(
      surface(
        """
        @Union
        enum Number {
          case whole(Int)
          case fractional(Double)
        }
        """
      ).unions.first
    )

    // Decode takes the first payload that succeeds, so the reported order is the decode order. A
    // consumer that reorders these describes a different union.
    #expect(union.members.map(\.name) == ["whole", "fractional"])
  }

  @Test
  func `Reports a labeled associated value by its type`() throws {
    let union = try #require(
      surface(
        """
        @Union
        enum Identifier {
          case id(value: Int)
        }
        """
      ).unions.first
    )

    // The label is Swift-side construction detail; the boundary only sees the payload type.
    #expect(union.members.map(\.name) == ["id"])
    #expect(union.members.map(\.type) == [.primitive(name: "Int", jsType: .number)])
  }

  @Test
  func `Skips cases the macro rejects`() throws {
    let union = try #require(
      surface(
        """
        @Union
        enum Mixed {
          case text(String)
          case none
          case pair(Int, Int)
          case defaulted(Int = 0)
        }
        """
      ).unions.first
    )

    // Each of the three is a macro error, so no such alternative exists at runtime and reporting one
    // would describe a union the module never accepts.
    #expect(union.members.map(\.name) == ["text"])
  }

  @Test
  func `Reports each case of a multi-case declaration`() throws {
    let union = try #require(
      surface(
        """
        @Union
        enum Source {
          case text(String), count(Int)
        }
        """
      ).unions.first
    )

    #expect(union.members.map(\.name) == ["text", "count"])
  }

  @Test
  func `Ignores an enum without the @Union attribute`() {
    let visitor = surface(
      """
      enum Plain {
        case text(String)
      }
      enum Raw: String {
        case a
      }
      """
    )
    // Detection is attribute-driven: no @Union, no report.
    #expect(visitor.unions.isEmpty)
  }

  @Test
  func `Reports an enum that is both @Union and Enumerable only as a union`() {
    let visitor = surface(
      """
      @Union
      enum Weird: String, Enumerable {
        case text(String)
      }
      """
    )

    // @Union is checked first and wins. Its cases carry payloads rather than raw values, so there
    // would be nothing to report as an enum, and reporting the type in both arrays would describe two
    // contradictory JS types for one declaration.
    #expect(visitor.unions.map(\.name) == ["Weird"])
    #expect(visitor.enums.isEmpty)
  }

  @Test
  func `Reports a union and an Enumerable enum side by side`() {
    let visitor = surface(
      """
      @Union
      enum Source {
        case text(String)
      }

      enum Status: String, Enumerable {
        case active
      }
      """
    )

    // The two kinds coexist in one file: one recognized by attribute, the other by conformance.
    #expect(visitor.unions.map(\.name) == ["Source"])
    #expect(visitor.enums.map(\.name) == ["Status"])
  }

  @Test
  func `Reports a nested @Union under its qualified name`() {
    let visitor = surface(
      """
      @ExpoModule
      final class M {
        @Union
        enum Source {
          case text(String)
        }
      }
      """
    )
    #expect(visitor.unions.map(\.name) == ["M.Source"])
    #expect(visitor.unions.first?.members.map(\.name) == ["text"])
  }

  @Test
  func `Reports a union whose payloads are composed types`() throws {
    let union = try #require(
      surface(
        """
        @Union
        enum Payload {
          case many([String])
          case maybe(Int?)
          case table([String: Double])
        }
        """
      ).unions.first
    )

    #expect(
      union.members.map(\.type) == [
        .array(element: .primitive(name: "String", jsType: .string)),
        .optional(wrapped: .primitive(name: "Int", jsType: .number)),
        .dictionary(
          key: .primitive(name: "String", jsType: .string),
          value: .primitive(name: "Double", jsType: .number)
        ),
      ]
    )
  }
}

@Suite("Exports surface: views")
struct ViewSurfaceTests {
  @Test
  func `Extracts an @ExpoView class with its props type`() throws {
    let view = try #require(
      surface(
        """
        @ExpoView<CardProps>
        public final class CardView: ExpoNativeView {
          func didUpdateProps(_ diff: CardProps.Diff) {}
        }
        """
      ).views.first
    )

    #expect(view.name == "CardView")
    // Without a name argument, the JS name is the class name.
    #expect(view.jsName == "CardView")
    #expect(view.propsType == "CardProps")
    // The props are copied in once every file has been walked.
    #expect(view.props == nil)
    #expect(view.events == nil)
    #expect(view.accessLevel == "public")
    #expect(view.file == "Test.swift")
  }

  @Test
  func `Extracts the functions of an @ExpoView class, which return promises`() throws {
    let view = try #require(
      surface(
        """
        @ExpoView<PlayerProps>
        public final class PlayerView: ExpoNativeView {
          @JS public func play() {}
          @JS("seekTo") func seek(to time: Double) async throws -> Bool { true }
          @JS static func create() {}
          @JS(.withAsync("stopAsync")) func stop() {}
          @JS func attach(in runtime: borrowing JavaScriptRuntime) {}
          func reset() {}
        }
        """
      ).views.first
    )

    // The macro reports the static function, `.withAsync` and the runtime parameter on a view, and binds none of them.
    #expect(view.functions.map(\.name) == ["play", "seek"])
    #expect(view.functions.map(\.jsName) == ["play", "seekTo"])
    // A view function runs on the main actor, so JavaScript gets a promise also from a synchronous one.
    #expect(view.functions.map(\.isAsync) == [true, true])
    #expect(view.functions.map(\.isThrowing) == [false, true])
    #expect(view.functions[1].parameters.map(\.name) == ["time"])
  }

  @Test
  func `Extracts the functions of an @ExpoView class that run on the JavaScript thread`() throws {
    let view = try #require(
      surface(
        """
        @ExpoView<PlayerProps>
        public final class PlayerView: ExpoNativeView {
          @JS nonisolated func currentTime() -> Double { 0 }
          @JS @JavaScriptActor func describe(_ style: String, in runtime: borrowing JavaScriptRuntime) -> String { "" }
          @JS nonisolated func load(_ url: String) async throws -> Bool { true }
          @JS nonisolated func attach(in runtime: borrowing JavaScriptRuntime) async {}
        }
        """
      ).views.first
    )

    // A `nonisolated` or `@JavaScriptActor` function runs on the JavaScript thread, so JavaScript gets a promise only
    // from an `async` one. The macro reports the runtime parameter of an `async` one, and doesn't bind it.
    #expect(view.functions.map(\.name) == ["currentTime", "describe", "load"])
    #expect(view.functions.map(\.isAsync) == [false, false, true])
    #expect(view.functions[1].parameters.map(\.name) == ["style"])
  }

  @Test
  func `Extracts the properties of an @ExpoView class`() throws {
    let view = try #require(
      surface(
        """
        @ExpoView<PlayerProps>
        public final class PlayerView: ExpoNativeView {
          @JS public var position: Double { 0 }
          @JS("volume") var volumeLevel: Double {
            get { 1 }
            set {}
          }
          @JS @JavaScriptActor var title: String { "" }
          @JS nonisolated var kind: String { "" }
          @JS var level = 1.0
          @JS @JavaScriptActor var rate = 1.0
          @JS nonisolated var progress = 0.0
          @JS nonisolated var date = Date()
          @JS nonisolated weak var owner: Owner?
          @JS @MainActor var isPlaying: Bool { false }
          @JS lazy var label = ""
          @JS(.cached) var subtitle: String { "" }
          @JS static var count: Int { 0 }
        }
        """
      ).views.first
    )

    // The macro reports a property isolated to another global actor than `@JavaScriptActor`, a stored `var` that is
    // neither `nonisolated` nor `@JavaScriptActor` or that the mutex can't keep, and a `lazy`, `.cached` or static one
    // on a view, and binds none of them.
    #expect(view.properties.map(\.jsName) == ["position", "volume", "title", "kind", "rate", "progress"])
    #expect(view.properties.map(\.isSettable) == [false, true, false, false, true, true])
  }

  @Test
  func `Extracts an @ExpoView struct with its props type`() throws {
    let view = try #require(
      surface(
        """
        @ExpoView<SliderProps>("Slider")
        public struct SliderView: View {
          public var body: some View {
            EmptyView()
          }
        }
        """
      ).views.first
    )

    #expect(view.name == "SliderView")
    #expect(view.jsName == "Slider")
    #expect(view.propsType == "SliderProps")
    #expect(view.accessLevel == "public")
  }

  @Test
  func `Reads the JS name of a view from its name argument`() throws {
    let view = try #require(
      surface(
        """
        @ExpoView<CardProps>("FancyCard")
        public final class CardView: ExpoNativeView {}
        """
      ).views.first
    )

    #expect(view.name == "CardView")
    #expect(view.jsName == "FancyCard")
    #expect(view.propsType == "CardProps")
  }

  @Test
  func `Reports a view whose attribute is qualified with ExpoModulesCore`() {
    let visitor = surface(
      """
      @ExpoModulesCore.ExpoView<CardProps>
      final class CardView: ExpoNativeView {}

      @ExpoModulesCore.ViewProps
      struct CardProps {
        var title: String = ""
      }
      """
    )

    #expect(visitor.views.map(\.propsType) == ["CardProps"])
    #expect(visitor.viewProps.map(\.name) == ["CardProps"])
  }

  @Test
  func `Reads isOptional from the type, so every spelling of an optional counts`() throws {
    let props = try #require(
      surface(
        """
        @ViewProps
        struct CardProps {
          var a: Int? = nil
          var b: (Int?) = nil
          var c: Optional<Int> = nil
          var d: Int! = nil
          var e: Int = 0
        }
        """
      ).viewProps.first
    )

    #expect(props.props.map(\.isOptional) == [true, true, true, true, false])
  }

  @Test
  func `Reports only file-scope views with a props type`() {
    let visitor = surface(
      """
      enum Outer {
        @ExpoView<CardProps>
        final class NestedView: ExpoNativeView {}
      }

      // The macro rejects a view without its props type.
      @ExpoView
      final class BareView: ExpoNativeView {}

      // `@ExpoView` applies only to a class or a struct.
      @ExpoView<CardProps>
      enum NotAView {}
      """
    )

    #expect(visitor.views.isEmpty)
  }

  @Test
  func `Extracts the value props and events of a @ViewProps struct`() throws {
    let props = try #require(
      surface(
        """
        @ViewProps
        public struct CardProps {
          var title: String = ""
          public var radius = 4.0
          var subtitle: String?
          var onTap: () -> Void
          var onClose: (CloseEvent) -> Void = { _ in }
          var onMove: @Sendable (Point) -> Void
        }
        """
      ).viewProps.first
    )

    #expect(props.name == "CardProps")

    #expect(props.props.map(\.name) == ["title", "radius", "subtitle"])
    #expect(
      props.props.map(\.type) == [
        .primitive(name: "String", jsType: .string),
        // The type of a literal initial value is inferred, as in the macro.
        .primitive(name: "Double", jsType: .number),
        .optional(wrapped: .primitive(name: "String", jsType: .string)),
      ]
    )
    #expect(props.props.map(\.isOptional) == [false, false, true])
    #expect(props.props.map(\.defaultValue) == ["\"\"", "4.0", nil])
    #expect(props.props.map(\.accessLevel) == [nil, "public", nil])

    // Event names are reported verbatim: a view event is a React prop name, so no `on` is stripped.
    #expect(props.events.map(\.name) == ["onTap", "onClose", "onMove"])
    #expect(props.events.map(\.payload) == [nil, .ref(name: "CloseEvent"), .ref(name: "Point")])
  }

  @Test
  func `Leaves out the properties that the macro doesn't treat as props`() throws {
    let props = try #require(
      surface(
        """
        @ViewProps
        struct CardProps {
          var a: Int = 0, b: Int = 1
          var observed: Int = 0 {
            didSet {}
          }
          var settable: Int {
            get { 0 }
            set {}
          }
          var computed: Int { 0 }
          static var shared: Int = 0
          private var secret: Int = 0
          fileprivate var hidden: Int = 0
          lazy var cache: Int = 0
          var untyped = makeValue()
          #if os(iOS)
          var conditional: Int = 0
          #endif
          var onOptional: (() -> Void)?
          var onValue: () -> Int
        }
        """
      ).viewProps.first
    )

    // Each binding of a declaration is a prop, and so is a property with observers or a setter.
    #expect(props.props.map(\.name) == ["a", "b", "observed", "settable"])
    // An optional event and one that returns a value are errors in the macro.
    #expect(props.events.isEmpty)
  }

  @Test
  func `Reports a nested @ViewProps struct under its qualified name`() {
    let visitor = surface(
      """
      extension CardView {
        @ViewProps
        struct Props {
          var title: String = ""
        }
      }

      // `@ViewProps` applies only to a struct.
      @ViewProps
      final class NotProps {}
      """
    )

    #expect(visitor.viewProps.map(\.name) == ["CardView.Props"])
  }

  @Test
  func `Reports the props type that a @ViewProps struct extends`() {
    let visitor = surface(
      """
      @ViewProps(extending: Theme.`CommonProps`.self)
      struct ButtonProps {}

      @ViewProps
      struct CommonProps {}

      // The macro rejects any other argument.
      @ViewProps(extending: CommonProps)
      struct InvalidProps {}
      """
    )

    #expect(visitor.viewProps.map(\.baseLookupName) == ["Theme.CommonProps", nil, nil])
  }

  @Test
  func `Reports the platforms of views, props, and events in #if blocks`() throws {
    let visitor = surface(
      """
      #if os(iOS)
      @ExpoView<CardProps>
      final class CardView: ExpoNativeView {}
      #endif

      @ViewProps
      struct CardProps {
        @available(iOS 17.0, *)
        var title: String = ""
        var onTap: () -> Void
      }
      """
    )

    let view = try #require(visitor.views.first)
    #expect(view.platforms == [ExportedPlatform(name: "iOS", introduced: nil)])

    let props = try #require(visitor.viewProps.first)
    #expect(props.props.first?.platforms.first == ExportedPlatform(name: "iOS", introduced: "17.0"))
    #expect(props.events.first?.platforms.map(\.name) == applePlatforms)
  }
}

@Suite("Exports surface: events")
struct EventSurfaceTests {
  @Test
  func `Extracts @Event members with payload, JS name, and dispatch`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class PlayerModule {
          @Event
          var onStatusChange: (StatusPayload) -> Void

          @Event
          var onFinish: () -> Void

          @Event("legacyName")
          var onRenamed: (Int) -> Void

          @Event(.inline)
          var onTick: (Double) -> Void

          @Event("tock", .blocking)
          var onTock: () -> Void

          @Event(EventOptions.inline)
          var onBeat: () -> Void

          // Not an event: a plain @JS member.
          @JS
          func play() {}
        }
        """
      ).modules.first
    )

    #expect(module.events.map(\.name) == ["onStatusChange", "onFinish", "onRenamed", "onTick", "onTock", "onBeat"])

    // The conventional `on` prefix is stripped for the JS name; the Swift name is kept separately.
    let status = try #require(module.events.first { $0.name == "onStatusChange" })
    #expect(status.jsName == "statusChange")
    #expect(status.payload == .ref(name: "StatusPayload"))
    #expect(status.dispatch == .scheduled)

    // A `() -> Void` event has no payload.
    let finish = try #require(module.events.first { $0.name == "onFinish" })
    #expect(finish.jsName == "finish")
    #expect(finish.payload == nil)

    // An explicit override is used verbatim, never transformed.
    let renamed = try #require(module.events.first { $0.name == "onRenamed" })
    #expect(renamed.jsName == "legacyName")

    let tick = try #require(module.events.first { $0.name == "onTick" })
    #expect(tick.dispatch == .inline)

    // The option combines with a name override, and the qualified spelling counts too.
    let tock = try #require(module.events.first { $0.name == "onTock" })
    #expect(tock.jsName == "tock")
    #expect(tock.dispatch == .blocking)
    let beat = try #require(module.events.first { $0.name == "onBeat" })
    #expect(beat.jsName == "beat")
    #expect(beat.dispatch == .inline)

    // Events are collected separately from functions and properties.
    #expect(module.functions.map(\.name) == ["play"])
    #expect(module.properties.isEmpty)
  }

  /// Pins the derivation against `EventMacro`'s copy: a drift produces listener names the module
  /// never emits.
  @Test(arguments: [
    ("onStatusChange", "statusChange"),
    // A leading acronym run keeps its last capital, which starts the next word.
    ("onURLChange", "urlChange"),
    ("onURL", "url"),
    // No `on` prefix, or no capital after it: passed through verbatim.
    ("statusChange", "statusChange"),
    ("online", "online"),
    ("on", "on"),
  ])
  func `Derives the JS event name the way the macro does`(swiftName: String, expected: String) throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class EventsModule {
          @Event
          var \(swiftName): (Int) -> Void
        }
        """
      ).modules.first
    )

    #expect(module.events.map(\.jsName) == [expected])
  }

  @Test
  func `Extracts @Event members on a shared object`() throws {
    let sharedObject = try #require(
      surface(
        """
        @SharedObject
        final class Download: SharedObject {
          @Event
          var onProgress: (Double) -> Void
        }
        """
      ).sharedObjects.first
    )

    let progress = try #require(sharedObject.events.first)
    #expect(progress.name == "onProgress")
    #expect(progress.jsName == "progress")
    #expect(progress.payload == .primitive(name: "Double", jsType: .number))
  }

  /// Every shape `EventMacro.validatedEvent(of:on:)` rejects. None expands to an event at runtime.
  @Test
  func `Skips an @Event the macro would reject`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class BadEventsModule {
          // Not a function type.
          @Event
          var notAFunction: Int

          // No type annotation at all.
          @Event
          var untyped = 0

          // Events are emitted from an instance.
          @Event
          static var onStatic: (Int) -> Void

          // The macro synthesizes a computed getter, which a 'let' cannot be.
          @Event
          let onLet: (Int) -> Void

          // An event dispatches to JS and has no return value.
          @Event
          var onReturns: (Int) -> String

          // At most one payload parameter.
          @Event
          var onTwoParams: (Int, String) -> Void

          // The macro synthesizes the getter, so hand-written accessors are rejected.
          @Event
          var onComputed: (Int) -> Void { { _ in } }

          // An initial value is rejected; the macro synthesizes the closure.
          @Event
          var onInitialized: (Int) -> Void = { _ in }

          @Event
          var onValid: () -> Void
        }
        """
      ).modules.first
    )

    #expect(module.events.map(\.name) == ["onValid"])
  }

  /// The macro accepts all four spellings, so the surface must too. The shared `isVoidType` accepts
  /// only the first two, which is why the event path has its own check.
  @Test
  func `Accepts every spelling of a Void event return`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class VoidSpellingsModule {
          @Event
          var onPlain: (Int) -> Void

          @Event
          var onEmptyTuple: (Int) -> ()

          @Event
          var onQualified: (Int) -> Swift.Void

          @Event
          var onParenthesized: (Int) -> (Void)
        }
        """
      ).modules.first
    )

    #expect(module.events.map(\.name) == ["onPlain", "onEmptyTuple", "onQualified", "onParenthesized"])
  }

  /// `@JS` and `@Event` on one property is a macro error. The scanner doesn't diagnose, but must
  /// not report the member twice.
  @Test
  func `Reports a property carrying both @JS and @Event only once`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class ConflictModule {
          @JS
          @Event
          var onBoth: (Int) -> Void
        }
        """
      ).modules.first
    )

    #expect(module.events.isEmpty)
    #expect(module.properties.map(\.name) == ["onBoth"])
  }

  @Test
  func `Unwraps attributed and parenthesized event function types`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class WrappedModule {
          @Event
          var onSendable: @Sendable (Int) -> Void

          @Event
          var onParenthesized: ((String) -> Void)
        }
        """
      ).modules.first
    )

    #expect(module.events.map(\.jsName) == ["sendable", "parenthesized"])
    #expect(
      module.events.map(\.payload) == [
        .primitive(name: "Int", jsType: .number),
        .primitive(name: "String", jsType: .string),
      ]
    )
  }
}

@Suite("Exports surface: scoping")
struct SurfaceScopingTests {
  @Test
  func `Ignores non-Expo types and nested modules`() {
    let visitor = surface(
      """
      final class Plain {
        @JS func notExported() {}
      }
      @ExpoModule
      final class Outer {
        @JS func exported() {}
        @ExpoModule
        final class Nested {
          @JS func nested() {}
        }
      }
      """
    )
    // A plain class contributes nothing. A nested @ExpoModule isn't reported either: autolinking
    // registers file-scope modules only, so it never loads.
    #expect(visitor.modules.map(\.name) == ["Outer"])
    #expect(visitor.modules.first?.functions.map(\.name) == ["exported"])
  }

  @Test
  func `Reports a nested module as no other kind`() {
    let visitor = surface(
      """
      enum Namespace {
        @ExpoModule
        @SharedObject
        final class Nested: SharedObject {}
      }
      """
    )
    #expect(visitor.modules.isEmpty)
    #expect(visitor.sharedObjects.isEmpty)
  }

  @Test
  func `Reports nested types under their qualified names`() {
    let visitor = surface(
      """
      @Record
      struct Options {
        enum Encoding: String, Enumerable { case hex }
        @Record
        struct Inner {
          @Union enum Value { case text(String) }
        }
        var encoding: Encoding = .hex
      }
      enum Namespace {
        @SharedObject("Image")
        final class NativeImage: SharedObject {}
      }
      final class Plain {
        @Record struct Point { var x: Double }
      }
      """
    )
    // The fields of a record don't include its nested types, which are reported on their own.
    #expect(visitor.records.map(\.name) == ["Options", "Options.Inner", "Plain.Point"])
    #expect(visitor.records.first?.properties.map(\.name) == ["encoding"])
    #expect(visitor.enums.map(\.name) == ["Options.Encoding"])
    #expect(visitor.unions.map(\.name) == ["Options.Inner.Value"])
    // The default JS name is the declared name, as the macro spells it; only `name` is qualified.
    #expect(visitor.sharedObjects.map(\.name) == ["Namespace.NativeImage"])
    #expect(visitor.sharedObjects.map(\.jsName) == ["Image"])
  }

  @Test
  func `Qualifies a type declared in an extension with the extended type`() {
    let visitor = surface(
      """
      extension Options {
        enum Encoding: String, Enumerable { case hex }
      }
      extension Media.Player {
        @Record struct Settings { var volume: Double }
      }
      """
    )
    #expect(visitor.enums.map(\.name) == ["Options.Encoding"])
    #expect(visitor.records.map(\.name) == ["Media.Player.Settings"])
  }

  @Test
  func `Qualifies a nested type without the backticks of its enclosing types`() {
    let visitor = surface(
      """
      struct `Type` {
        enum Mode: String, Enumerable { case a }
      }
      extension `Default` {
        enum Mode: String, Enumerable { case a }
      }
      """
    )
    #expect(visitor.enums.map(\.name) == ["Type.Mode", "Default.Mode"])
  }

  @Test
  func `Ignores types local to a function body or a closure`() {
    let visitor = surface(
      """
      @ExpoModule
      final class M {
        @JS func f() {
          enum Local: String, Enumerable { case a }
        }
        @JS var g: Int {
          @Record struct Local { var x: Int }
          return 0
        }
      }
      func free() {
        @Record struct Local { var x: Int }
      }
      let closure = {
        enum Local: String, Enumerable { case a }
      }
      """
    )
    #expect(visitor.enums.isEmpty)
    #expect(visitor.records.isEmpty)
  }

  @Test
  func `Routes each macro to its own bucket`() {
    let visitor = surface(
      """
      @ExpoModule final class M {}
      @SharedObject final class S: SharedObject {}
      @Record struct R { var x: Int = 0 }
      enum E: String, Enumerable { case a }
      @Union enum U { case a(Int) }
      """
    )
    #expect(visitor.modules.map(\.name) == ["M"])
    #expect(visitor.sharedObjects.map(\.name) == ["S"])
    #expect(visitor.records.map(\.name) == ["R"])
    #expect(visitor.enums.map(\.name) == ["E"])
    #expect(visitor.unions.map(\.name) == ["U"])
  }
}

@Suite("Exports surface: backticked names")
struct BacktickedNameTests {
  @Test
  func `Reports backticked function, parameter, and property names without the backticks`() throws {
    let module = try #require(
      surface(
        """
        @ExpoModule
        final class M {
          @JS
          func `default`(`in` value: Int, `for`: String, _ `class`: Bool) {}

          @JS
          var `class`: Int = 0

          @Event
          var `onClass`: () -> Void
        }
        """
      ).modules.first
    )

    let function = try #require(module.functions.first)
    #expect(function.name == "default")
    #expect(function.jsName == "default")
    #expect(function.parameters.map(\.label) == ["in", "for", "_"])
    #expect(function.parameters.map(\.name) == ["value", "for", "class"])

    let property = try #require(module.properties.first)
    #expect(property.name == "class")
    #expect(property.jsName == "class")

    // The `on` prefix is read from the name, not from its spelling.
    let event = try #require(module.events.first)
    #expect(event.name == "onClass")
    #expect(event.jsName == "class")
  }

  @Test
  func `Derives a String raw value from a backticked case name without the backticks`() throws {
    let enumeration = try #require(
      surface(
        """
        enum Kind: String, Enumerable {
          case `class`
          case `default` = "`default`"
        }
        """
      ).enums.first
    )

    #expect(enumeration.cases.map(\.name) == ["class", "default"])
    // A written raw value is the literal's content, so its backticks are part of the value.
    #expect(enumeration.cases.map(\.rawValue) == ["class", "`default`"])
  }

  @Test
  func `Reports backticked type, record property, and union member names without the backticks`() {
    let visitor = surface(
      """
      @Record struct `Type` { var `default`: Int = 0 }
      @Union enum `Self` { case `struct`(Int) }
      """
    )
    #expect(visitor.records.map(\.name) == ["Type"])
    #expect(visitor.records.first?.properties.map(\.name) == ["default"])
    #expect(visitor.unions.map(\.name) == ["Self"])
    #expect(visitor.unions.first?.members.map(\.name) == ["struct"])
  }

  @Test
  func `Mirrors signed literal defaults, backticked tuple aliases, generic classes, throws(Never), and option bases`() {
    let visitor = surface(
      """
      @Record
      struct Limits {
        var min = -1
        var max = +2.5
        public private(set) var id: String
        var x, y: Int
        var empty: ()
      }

      @ViewProps
      struct SliderProps {
        var offset = -10
        var width, height: Double?
        private(set) var internalState = 0
      }

      @Union
      enum Mixed {
        case text(String)
        case empty(())
      }

      @ExpoModule(classes: [GenericBox<Int>.self])
      public final class MyModule: Module {
        typealias `Pair` = (Int, Int)

        @JS
        var delta = -1

        @JS
        var first, second: Int

        @JS
        var inferred = 1, typed: String

        @JS(OtherOptions.cached)
        var notCached: Int = 0

        @JS(ExpoModulesCore.JSOptions.cached)
        var cached: Int = 0

        @JS
        func neverThrows(_ pair: `Pair`, _ raw: (_: Int, _: String)) throws(Never) -> (_: Int) { 0 }

        @JS(Other.withAsync("ignored"), label: .withAsync("alsoIgnored"))
        func syncOnly() {}

        @JS(ExpoModulesCore.JSOptions.withAsync("syncAndAsync"))
        func sync() {}

        @Event(OtherOptions.inline)
        var onDefault: () -> Void

        @Event(ExpoModulesCore.EventOptions.blocking)
        var onBlocking: () -> Void
      }
      """
    )

    let record = visitor.records.first
    #expect(record?.properties.map(\.name) == ["min", "max", "id", "x", "y"])
    #expect(
      record?.properties.map(\.type)
        == [
          .primitive(name: "Int", jsType: .number),
          .primitive(name: "Double", jsType: .number),
          .primitive(name: "String", jsType: .string),
          .primitive(name: "Int", jsType: .number),
          .primitive(name: "Int", jsType: .number),
        ]
    )

    #expect(visitor.viewProps.first?.props.map(\.name) == ["offset", "width", "height"])
    #expect(
      visitor.viewProps.first?.props.map(\.type)
        == [
          .primitive(name: "Int", jsType: .number),
          .optional(wrapped: .primitive(name: "Double", jsType: .number)),
          .optional(wrapped: .primitive(name: "Double", jsType: .number)),
        ]
    )
    #expect(visitor.unions.first?.members.map(\.name) == ["text"])

    let module = visitor.modules.first
    #expect(module?.classes.map(\.name) == ["GenericBox<Int>"])

    let properties = Dictionary(uniqueKeysWithValues: (module?.properties ?? []).map { ($0.name, $0) })
    #expect(properties["delta"]?.type == .primitive(name: "Int", jsType: .number))
    #expect(properties["delta"]?.isSettable == true)
    #expect(properties["first"]?.type == .primitive(name: "Int", jsType: .number))
    #expect(properties["first"]?.isSettable == true)
    #expect(properties["second"]?.type == .primitive(name: "Int", jsType: .number))
    #expect(properties["inferred"]?.type == .primitive(name: "Int", jsType: .number))
    #expect(properties["typed"]?.type == .primitive(name: "String", jsType: .string))
    #expect(properties["notCached"]?.isSettable == true)
    #expect(properties["cached"]?.isSettable == false)

    let functions = Dictionary(uniqueKeysWithValues: (module?.functions ?? []).map { ($0.jsName ?? "", $0) })
    #expect(functions["neverThrows"]?.isThrowing == false)
    #expect(functions["neverThrows"]?.returns == .primitive(name: "Int", jsType: .number))
    #expect(
      functions["neverThrows"]?.parameters.map(\.type)
        == [
          .tuple(
            elements: [.primitive(name: "Int", jsType: .number), .primitive(name: "Int", jsType: .number)],
            name: "MyModule.Pair"
          ),
          .tuple(elements: [.primitive(name: "Int", jsType: .number), .primitive(name: "String", jsType: .string)]),
        ]
    )
    #expect(functions["ignored"] == nil)
    #expect(functions["alsoIgnored"] == nil)
    #expect(functions["syncAndAsync"]?.isAsync == true)

    let events = Dictionary(uniqueKeysWithValues: (module?.events ?? []).map { ($0.name, $0) })
    #expect(events["onDefault"]?.dispatch == .scheduled)
    #expect(events["onBlocking"]?.dispatch == .blocking)
  }
}

@Suite("scan-exports over a directory")
struct ScanExportsTests {
  /// Writes `files` (relative path, contents) into a fresh temp tree, runs `scanExports` over its
  /// root, and hands the result to `body`. The tree is removed afterward.
  private func withTree(
    _ files: [(String, String)],
    _ body: (ScanExportsResult) throws -> Void
  ) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "scanner-exports-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }

    for (relativePath, contents) in files {
      let url = root.appendingPathComponent(relativePath)
      try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    try body(scanExports(paths: [root.path]))
  }

  @Test
  func `Collects every kind across a tree, with absolute file paths and stats`() throws {
    try withTree([
      ("Module.swift", "@ExpoModule\nfinal class M { @JS func f() {} }"),
      ("Shared.swift", "@SharedObject\nfinal class S: SharedObject { @JS init() {} }"),
      ("Options.swift", "@Record\nstruct R { var name: String }"),
      ("Status.swift", "enum E: String, Enumerable { case a }"),
      ("Source.swift", "@Union\nenum U { case text(String) }"),
      ("View.swift", "@ExpoView<P>\nfinal class V: ExpoNativeView {}"),
      ("Props.swift", "@ViewProps\nstruct P { var title: String = \"\" }"),
      ("Plain.swift", "final class Plain {}"),
    ]) { result in
      #expect(result.exports.modules.map(\.name) == ["M"])
      #expect(result.exports.sharedObjects.map(\.name) == ["S"])
      #expect(result.exports.records.map(\.name) == ["R"])
      // An enum in a file carrying no macro attribute is still found: the pre-filter admits it on
      // the bare `Enumerable` conformance.
      #expect(result.exports.enums.map(\.name) == ["E"])
      #expect(result.exports.unions.map(\.name) == ["U"])
      #expect(result.exports.views.map(\.name) == ["V"])
      // The props struct is in another file, and its props are copied into the view.
      #expect(result.exports.views.first?.props?.map(\.name) == ["title"])
      // Reported paths are absolute: a relative one would get the current directory as its base URL.
      #expect(result.exports.modules.first.map { URL(filePath: $0.file).baseURL == nil } == true)
      #expect(result.schemaVersion == scanExportsSchemaVersion)
      // All eight files are read; the plain one (no macro, no conformance) isn't parsed.
      #expect(result.stats.filesScanned == 8)
      #expect(result.stats.filesParsed == 7)
    }
  }
}

@Suite("Ref resolution")
struct RefResolutionTests {
  /// Runs a full `scanExports` over one source file so refs resolve, then returns the surface. Ref
  /// resolution is a whole-scan pass, so it can't be exercised through `SurfaceVisitor` alone.
  private func resolvedSurface(_ source: String) throws -> ExportedSurface {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "scanner-refs-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }
    try source.write(to: root.appendingPathComponent("Source.swift"), atomically: true, encoding: .utf8)
    return scanExports(paths: [root.path]).exports
  }

  /// The parameter types of the first function on the first module, keyed by parameter name.
  private func parameterTypes(_ surface: ExportedSurface) throws -> [String: TypeNode] {
    let function = try #require(surface.modules.first?.functions.first)
    return Dictionary(uniqueKeysWithValues: function.parameters.map { ($0.name, $0.type) })
  }

  @Test
  func `Stamps each ref with the kind that declares it`() throws {
    let surface = try resolvedSurface(
      """
      enum Status: String, Enumerable { case playing }
      @Union enum Source { case text(String) }
      @Record struct Options { var name: String }
      @SharedObject final class Player: SharedObject {}

      @ExpoModule
      final class M {
        @JS func f(s: Status, u: Source, o: Options, p: Player, x: CGPoint) {}
      }
      """
    )
    let types = try parameterTypes(surface)

    #expect(types["s"] == .ref(name: "Status", refKind: .enum, jsTypeOverride: .string))
    #expect(types["u"] == .ref(name: "Source", refKind: .union))
    #expect(types["o"] == .ref(name: "Options", refKind: .record))
    #expect(types["p"] == .ref(name: "Player", refKind: .sharedObject))
    // A name the scan never declared stays unresolved: a platform convertible the consumer resolves
    // against its own catalog, not an error.
    #expect(types["x"] == .ref(name: "CGPoint"))
  }

  @Test
  func `Reports the functions and properties of a view like those of a module`() throws {
    let surface = try resolvedSurface(
      """
      enum Status: String, Enumerable { case playing }
      @Record struct Options { var name: String = "" }
      @SharedObject final class Player: SharedObject {}

      @ViewProps
      struct CardProps {}

      @ExpoModule
      final class CardModule {
        @JS func load(_ options: Options, player: Player?) async throws -> Status { .playing }
        @JS var status: Status { .playing }
      }

      @ExpoView<CardProps>
      final class CardView: ExpoNativeView {
        @JS func load(_ options: Options, player: Player?) async throws -> Status { .playing }
        @JS var status: Status { .playing }
      }
      """
    )
    let module = try #require(surface.modules.first)
    let view = try #require(surface.views.first)

    // The refs resolve the same way, and only the `file` and the declaring type differ.
    #expect(view.functions == module.functions)
    #expect(view.properties == module.properties)
    #expect(view.functions.first?.returns == .ref(name: "Status", refKind: .enum, jsTypeOverride: .string))
  }

  @Test
  func `Copies the props and events of a view's props struct into the view`() throws {
    let surface = try resolvedSurface(
      """
      @Record struct TapEvent { var x: Double }
      enum Size: String, Enumerable { case small }

      @ViewProps
      struct CardProps {
        var size: Size = .small
        var onTap: (TapEvent) -> Void
      }

      @ExpoView<CardProps>
      final class CardView: ExpoNativeView {}

      @ExpoView<CardProps>
      final class OtherCardView: ExpoNativeView {}

      @ViewProps
      struct UnusedProps {
        var title: String = ""
      }

      @ExpoView<MissingProps>
      final class MissingView: ExpoNativeView {}
      """
    )

    #expect(surface.views.map(\.name) == ["CardView", "OtherCardView", "MissingView"])
    #expect(surface.views.map(\.propsType) == ["CardProps", "CardProps", "MissingProps"])

    // A props struct shared by two views is copied into each, with its refs resolved.
    for view in surface.views.prefix(2) {
      #expect(view.props?.map(\.type) == [.ref(name: "Size", refKind: .enum, jsTypeOverride: .string)])
      #expect(view.events?.map(\.payload) == [.ref(name: "TapEvent", refKind: .record)])
    }

    // A props type the scan doesn't declare leaves the props unknown, which differs from no props.
    let missing = try #require(surface.views.last)
    #expect(missing.props == nil)
    #expect(missing.events == nil)

    // A props struct no view uses is not reported, and it isn't a ref kind either.
    let data = try JSONEncoder().encode(surface)
    let json = String(decoding: data, as: UTF8.self)
    #expect(!json.contains("UnusedProps"))
    #expect(!json.contains("viewProps"))
  }

  @Test
  func `Keeps the generic arguments of a props type the scan doesn't declare`() throws {
    let surface = try resolvedSurface(
      """
      @ExpoView<ExternalProps<Int>>
      final class ExternalView: ExpoNativeView {}

      @ExpoView<`Props`>
      final class BacktickedView: ExpoNativeView {}
      """
    )

    #expect(surface.views.map(\.propsType) == ["ExternalProps<Int>", "Props"])
    #expect(surface.views.map(\.props) == [nil, nil])
    // The lookup name isn't encoded.
    let data = try JSONEncoder().encode(surface.views)
    #expect(!String(decoding: data, as: UTF8.self).contains("propsTypeLookupName"))
  }

  @Test
  func `Merges the props of a props struct declared in #if branches, by the view's platforms`() throws {
    let surface = try resolvedSurface(
      """
      #if os(iOS)
      @ViewProps
      struct CardProps {
        var pictureInPicture: Bool = false
        var onEnterPictureInPicture: () -> Void
      }
      #else
      @ViewProps
      struct CardProps {
        var title: String = ""
      }
      #endif

      @ExpoView<CardProps>
      final class CardView: ExpoNativeView {}

      #if os(iOS)
      @ExpoView<CardProps>
      final class PhoneCardView: ExpoNativeView {}
      #endif

      #if os(tvOS)
      @ExpoView<CardProps>
      final class TVCardView: ExpoNativeView {}
      #endif
      """
    )
    let views = Dictionary(uniqueKeysWithValues: surface.views.map { ($0.name, $0) })

    // An unconditional view gets the members of both declarations, each with its own platforms.
    let card = try #require(views["CardView"])
    #expect(card.props?.map(\.name) == ["pictureInPicture", "title"])
    #expect(card.props?.map { $0.platforms.map(\.name) } == [["iOS"], ["macOS", "tvOS", "watchOS", "visionOS"]])
    #expect(card.events?.map(\.name) == ["onEnterPictureInPicture"])

    // A view on one platform gets only the declaration that builds there.
    #expect(views["PhoneCardView"]?.props?.map(\.name) == ["pictureInPicture"])
    #expect(views["PhoneCardView"]?.events?.map(\.name) == ["onEnterPictureInPicture"])
    #expect(views["TVCardView"]?.props?.map(\.name) == ["title"])
    #expect(views["TVCardView"]?.events == [])
  }

  @Test
  func `Reports a view qualified with ExpoModulesCore through scan-exports`() throws {
    let surface = try resolvedSurface(
      """
      @ExpoModulesCore.ExpoView<CardProps>
      final class CardView: ExpoNativeView {}

      @ExpoModulesCore.ViewProps
      struct CardProps {
        var title: String = ""
      }
      """
    )

    #expect(surface.views.map(\.name) == ["CardView"])
    #expect(surface.views.first?.props?.map(\.name) == ["title"])
  }

  @Test
  func `Finds a nested props struct and resolves the refs in it from the struct`() throws {
    let surface = try resolvedSurface(
      """
      enum Size: String, Enumerable { case small }

      @ExpoView<CardView.Props>
      final class CardView: ExpoNativeView {}

      extension CardView {
        @ViewProps
        struct Props {
          enum Size: Int, Enumerable { case large }

          var size: Size = .large
        }
      }
      """
    )

    let view = try #require(surface.views.first)
    #expect(view.propsType == "CardView.Props")
    #expect(view.props?.map(\.name) == ["size"])
    #expect(view.events == [])
    // `Size` names the enum nested in the props struct, not the one at file scope.
    #expect(view.props?.first?.type == .ref(name: "CardView.Props.Size", refKind: .enum, jsTypeOverride: .number))
  }

  @Test
  func `Adds the props and events of the props that a view's props struct extends`() throws {
    let surface = try resolvedSurface(
      """
      @Record struct TapEvent { var x: Double }
      enum Size: String, Enumerable { case small }

      extension Theme {
        @ViewProps
        struct CommonProps {
          enum Size: Int, Enumerable { case large }

          var size: Size = .large
          var testID: String?
          var onGlobalEvent: (TapEvent) -> Void
        }
      }

      @ViewProps(extending: Theme.CommonProps.self)
      struct ButtonProps {
        var title: String = ""
        var onTap: () -> Void
      }

      @ViewProps(extending: `ButtonProps`.self)
      struct IconButtonProps {
        var icon: Size = .small
      }

      @ViewProps(extending: ExternalProps.self)
      struct ExternalButtonProps {
        var title: String = ""
      }

      @ExpoView<IconButtonProps>
      final class IconButtonView: ExpoNativeView {}

      @ExpoView<ExternalButtonProps>
      final class ExternalButtonView: ExpoNativeView {}
      """
    )
    let views = Dictionary(uniqueKeysWithValues: surface.views.map { ($0.name, $0) })

    // The own props come first, then those of each struct that the props extend, as in `PropName.allCases`.
    let iconButton = try #require(views["IconButtonView"])
    #expect(iconButton.propsType == "IconButtonProps")
    #expect(iconButton.props?.map(\.name) == ["icon", "title", "size", "testID"])
    #expect(iconButton.events?.map(\.name) == ["onTap", "onGlobalEvent"])
    // Each `Size` is looked up from the struct that declares the prop.
    #expect(
      iconButton.props?.map(\.type).first == .ref(name: "Size", refKind: .enum, jsTypeOverride: .string)
    )
    #expect(
      iconButton.props?.map(\.type)[2]
        == .ref(name: "Theme.CommonProps.Size", refKind: .enum, jsTypeOverride: .number)
    )
    #expect(iconButton.events?.last?.payload == .ref(name: "TapEvent", refKind: .record))

    // A base that the scan doesn't declare adds nothing.
    let externalButton = try #require(views["ExternalButtonView"])
    #expect(externalButton.props?.map(\.name) == ["title"])
    #expect(externalButton.events == [])

    // The scope that the refs are looked up from isn't encoded.
    let data = try JSONEncoder().encode(surface.views)
    #expect(!String(decoding: data, as: UTF8.self).contains("scope"))
  }

  @Test
  func `Stops at props that extend themselves`() throws {
    let surface = try resolvedSurface(
      """
      @ViewProps(extending: SecondProps.self)
      struct FirstProps {
        var first: String = ""
      }

      @ViewProps(extending: FirstProps.self)
      struct SecondProps {
        var second: String = ""
      }

      @ExpoView<FirstProps>
      final class LoopView: ExpoNativeView {}
      """
    )

    #expect(surface.views.first?.props?.map(\.name) == ["first", "second"])
  }

  @Test
  func `Child @ViewProps(extending:) shadows base props and events of the same name`() throws {
    let surface = try resolvedSurface(
      """
      @ViewProps
      struct BaseProps {
        var title: String = ""
        var count: Int = 0
        var onChange: (Int) -> Void
        var onReady: () -> Void
      }

      @ViewProps(extending: BaseProps.self)
      struct ChildProps {
        var title: Int = 1
        var onChange: (String) -> Void
      }

      @ExpoView<ChildProps>
      final class ChildView: ExpoNativeView {}
      """
    )

    let view = try #require(surface.views.first)
    #expect(view.props?.map(\.name) == ["title", "count"])
    #expect(view.props?.first?.type == .primitive(name: "Int", jsType: .number))
    #expect(view.events?.map(\.name) == ["onChange", "onReady"])
    #expect(view.events?.first?.payload == .primitive(name: "String", jsType: .string))
  }

  @Test
  func `Per-platform #if branches extending different @ViewProps bases keep each base's props on its own platforms`()
    throws
  {
    let surface = try resolvedSurface(
      """
      @ViewProps
      struct IOSBaseProps {
        var title: String = ""
        var onChange: (String) -> Void
      }

      @ViewProps
      struct OtherBaseProps {
        var title: Int = 0
        var onChange: (Int) -> Void
      }

      #if os(iOS)
      @ViewProps(extending: IOSBaseProps.self)
      struct ChildProps {}
      #else
      @ViewProps(extending: OtherBaseProps.self)
      struct ChildProps {}
      #endif

      @ExpoView<ChildProps>
      final class ChildView: ExpoNativeView {}
      """
    )

    let view = try #require(surface.views.first)
    let titles = try #require(view.props?.filter { $0.name == "title" })
    #expect(titles.count == 2)
    #expect(titles[0].type == .primitive(name: "String", jsType: .string))
    #expect(titles[0].platforms.map(\.name) == ["iOS"])
    #expect(titles[1].type == .primitive(name: "Int", jsType: .number))
    #expect(titles[1].platforms.map(\.name) == ["macOS", "tvOS", "watchOS", "visionOS"])

    let events = try #require(view.events?.filter { $0.name == "onChange" })
    #expect(events.count == 2)
    #expect(events[0].payload == .primitive(name: "String", jsType: .string))
    #expect(events[0].platforms.map(\.name) == ["iOS"])
    #expect(events[1].payload == .primitive(name: "Int", jsType: .number))
    #expect(events[1].platforms.map(\.name) == ["macOS", "tvOS", "watchOS", "visionOS"])
  }

  @Test
  func `A platform-scoped @ViewProps(extending:) shadowing a cross-platform base drops the shadowed base member`()
    throws
  {
    let surface = try resolvedSurface(
      """
      @ViewProps
      struct BaseProps {
        var title: String = ""
        var count: Int = 0
        var onChange: (String) -> Void
        var onReady: () -> Void
      }

      #if os(iOS)
      @ViewProps(extending: BaseProps.self)
      struct IOSProps {
        var title: Int = 1
        var onChange: (Int) -> Void
      }

      @ExpoView<IOSProps>
      final class IOSView: ExpoNativeView {}
      #endif

      #if os(iOS)
      @ViewProps(extending: BaseProps.self)
      struct PartialProps {
        var title: Int = 1
      }
      #elseif os(macOS)
      @ViewProps(extending: BaseProps.self)
      struct PartialProps {}
      #endif

      #if os(iOS) || os(macOS)
      @ExpoView<PartialProps>
      final class PartialView: ExpoNativeView {}
      #endif
      """
    )

    let byName = Dictionary(uniqueKeysWithValues: surface.views.map { ($0.name, $0) })
    let iosView = try #require(byName["IOSView"])
    #expect(iosView.props?.map(\.name) == ["title", "count"])
    #expect(iosView.props?.first?.type == .primitive(name: "Int", jsType: .number))
    #expect(iosView.events?.map(\.name) == ["onChange", "onReady"])
    #expect(iosView.events?.first?.payload == .primitive(name: "Int", jsType: .number))

    let partialView = try #require(byName["PartialView"])
    let partialTitles = try #require(partialView.props?.filter { $0.name == "title" })
    #expect(partialTitles.count == 2)
    #expect(partialTitles[0].type == .primitive(name: "Int", jsType: .number))
    #expect(partialTitles[0].platforms.map(\.name) == ["iOS"])
    #expect(partialTitles[1].type == .primitive(name: "String", jsType: .string))
    #expect(partialTitles[1].platforms.map(\.name) == ["macOS"])
  }

  @Test
  func `Swift.Optional is recognized as optional in records, @JS parameters, and @ViewProps events`() throws {
    let scanned = surface(
      """
      @Record
      struct Options {
        var label: Swift.Optional<String>
      }

      @ExpoModule
      final class M {
        @JS func greet(_ name: Swift.Optional<String>, in runtime: Swift.Optional<JavaScriptRuntime>) {}
      }

      @ViewProps
      struct CardProps {
        var onTap: Swift.Optional<() -> Void>
      }
      """
    )
    let record = try #require(scanned.records.first)
    #expect(record.properties.first?.isOptional == true)
    #expect(record.properties.first?.type == .optional(wrapped: .primitive(name: "String", jsType: .string)))

    let fn = try #require(scanned.modules.first?.functions.first)
    #expect(fn.parameters.count == 1)
    #expect(fn.parameters.first?.type == .optional(wrapped: .primitive(name: "String", jsType: .string)))

    let props = try #require(scanned.viewProps.first)
    #expect(props.events.isEmpty)
    #expect(props.props.isEmpty)
  }

  @Test
  func `Resolves a backticked use site to its declaration`() throws {
    let surface = try resolvedSurface(
      """
      @Record struct `Type` { var name: String }

      @ExpoModule
      final class M {
        @JS func f(t: `Type`) {}
      }
      """
    )
    let types = try parameterTypes(surface)

    #expect(types["t"] == .ref(name: "Type", refKind: .record))
  }

  @Test
  func `An enum ref reports the category its raw value crosses as`() throws {
    let surface = try resolvedSurface(
      """
      enum Status: String, Enumerable { case playing }
      enum Priority: Int, Enumerable { case low }
      enum Mode: Enumerable { case on }

      @ExpoModule
      final class M {
        @JS func f(a: Status, b: Priority, c: Mode) {}
      }
      """
    )
    let types = try parameterTypes(surface)

    // The correction only the scanner can make: the category comes from the declaration's rawType,
    // which a node parsed at a use site never saw.
    #expect(types["a"]?.jsType == .string)
    #expect(types["b"]?.jsType == .number)
    // A bare Enumerable conformance has no raw type to go on, so it stays an object.
    #expect(types["c"]?.jsType == .object)
  }

  @Test
  func `Resolves refs nested inside containers`() throws {
    let surface = try resolvedSurface(
      """
      enum Status: String, Enumerable { case playing }

      @ExpoModule
      final class M {
        @JS func f(a: [Status], b: Status?, c: [String: Status]) {}
      }
      """
    )
    let types = try parameterTypes(surface)
    let resolved = TypeNode.ref(name: "Status", refKind: .enum, jsTypeOverride: .string)

    #expect(types["a"] == .array(element: resolved))
    #expect(types["b"] == .optional(wrapped: resolved))
    #expect(types["c"] == .dictionary(key: .primitive(name: "String", jsType: .string), value: resolved))
    // An optional reports its wrapped value's category, so the correction shows through.
    #expect(types["b"]?.jsType == .string)
  }

  @Test
  func `Resolves refs across files and in every reported position`() throws {
    let surface = try resolvedSurface(
      """
      @Record struct Options { var name: String }
      enum Status: String, Enumerable { case playing }

      @Record
      struct Wrapper { var options: Options }

      @Union
      enum Source { case options(Options) }

      @ExpoModule
      final class M {
        @JS var status: Status = .playing
        @JS func f() -> Options { Options(name: "") }
        @Event var onChange: (Status) -> Void
      }
      """
    )

    // A return type, a property type, an event payload, a record field, and a union member all go
    // through the same pass.
    let module = try #require(surface.modules.first)
    #expect(module.functions.first?.returns == .ref(name: "Options", refKind: .record))
    #expect(module.properties.first?.type == .ref(name: "Status", refKind: .enum, jsTypeOverride: .string))
    #expect(module.events.first?.payload == .ref(name: "Status", refKind: .enum, jsTypeOverride: .string))

    let wrapper = try #require(surface.records.first { $0.name == "Wrapper" })
    #expect(wrapper.properties.first?.type == .ref(name: "Options", refKind: .record))

    let union = try #require(surface.unions.first)
    #expect(union.members.first?.type == .ref(name: "Options", refKind: .record))
  }

  @Test
  func `Resolves a module-qualified use site to its declaration`() throws {
    let surface = try resolvedSurface(
      """
      enum Status: String, Enumerable { case playing }

      @ExpoModule
      final class M {
        @JS func f(s: Media.Status) {}
      }
      """
    )
    let types = try parameterTypes(surface)

    // A qualifier the scan doesn't declare is dropped, as the conformance and raw-type checks already
    // do. The resolved ref takes the declaration's name, so a consumer can match the two exactly.
    #expect(types["s"] == .ref(name: "Status", refKind: .enum, jsTypeOverride: .string))
  }

  @Test
  func `Leaves the native type of a SharedRef unresolved`() throws {
    let surface = try resolvedSurface(
      """
      @Record struct Options { var name: String }

      @SharedObject
      final class OptionsRef: SharedRef<Options> {}

      @ExpoModule
      final class M {
        @JS func f(o: SharedRef<Options>) {}
      }
      """
    )

    // `Options` here is the native object the ref holds, not a record crossing to JS.
    #expect(try parameterTypes(surface)["o"] == .sharedRef(native: .ref(name: "Options")))
    #expect(surface.sharedObjects.first?.sharedRef?.native == .ref(name: "Options"))
  }

  @Test
  func `Resolves a ref to a type nested in the type that uses it`() throws {
    let surface = try resolvedSurface(
      """
      @Record
      struct Options {
        enum Encoding: String, Enumerable {
          case hex
        }
        var encoding: Encoding = .hex
      }
      """
    )

    let options = try #require(surface.records.first)
    #expect(
      options.properties.first?.type
        == .ref(name: "Options.Encoding", refKind: .enum, jsTypeOverride: .string)
    )
  }

  @Test
  func `Resolves refs to a module's nested types from its members`() throws {
    let surface = try resolvedSurface(
      """
      @ExpoModule
      final class HapticsModule {
        enum NotificationType: String, Enumerable { case success }
        enum ImpactStyle: String, Enumerable { case light }

        @JS func notification(type: NotificationType, style: [ImpactStyle]) {}
      }
      """
    )
    let types = try parameterTypes(surface)

    #expect(
      types["type"] == .ref(name: "HapticsModule.NotificationType", refKind: .enum, jsTypeOverride: .string)
    )
    #expect(
      types["style"]
        == .array(element: .ref(name: "HapticsModule.ImpactStyle", refKind: .enum, jsTypeOverride: .string))
    )
  }

  @Test
  func `Looks a name up from the innermost scope outward`() throws {
    let surface = try resolvedSurface(
      """
      enum Encoding: Int, Enumerable { case utf8 }
      @Record struct Shared { var x: Int }

      @Record
      struct Options {
        enum Encoding: String, Enumerable { case hex }
        @Record
        struct Inner {
          var encoding: Encoding
          var shared: Shared
        }
      }

      @Record
      struct Other {
        var encoding: Encoding
        var nested: Options.Encoding
      }
      """
    )

    // From `Options.Inner`, the sibling in `Options` shadows the file-scope `Encoding`, and a name
    // declared only at file scope is still found.
    let inner = try #require(surface.records.first { $0.name == "Options.Inner" })
    #expect(
      inner.properties.map(\.type) == [
        .ref(name: "Options.Encoding", refKind: .enum, jsTypeOverride: .string),
        .ref(name: "Shared", refKind: .record),
      ]
    )

    // Outside `Options`, the bare name is the file-scope enum, and the nested one needs its qualifier.
    let other = try #require(surface.records.first { $0.name == "Other" })
    #expect(
      other.properties.map(\.type) == [
        .ref(name: "Encoding", refKind: .enum, jsTypeOverride: .number),
        .ref(name: "Options.Encoding", refKind: .enum, jsTypeOverride: .string),
      ]
    )
  }

  @Test
  func `Fills a module class's JS name from a shared object nested in the module`() throws {
    let surface = try resolvedSurface(
      """
      @ExpoModule(classes: [Statement.self])
      final class M {
        @SharedObject("SQLiteStatement")
        final class Statement: SharedObject {}
      }
      """
    )

    // The class takes the shared object's qualified name, so a consumer can match the two.
    #expect(surface.sharedObjects.map(\.name) == ["M.Statement"])
    #expect(surface.modules.first?.classes == [ExportedClass(name: "M.Statement", jsName: "SQLiteStatement")])
  }

  @Test
  func `Resolves a Self-qualified ref to the type nested in the use site`() throws {
    let surface = try resolvedSurface(
      """
      enum Mode: Int, Enumerable { case off }

      @ExpoModule
      final class M {
        enum Mode: String, Enumerable { case on }
        @JS func f(mode: Self.Mode) {}
      }
      """
    )
    let types = try parameterTypes(surface)

    #expect(types["mode"] == .ref(name: "M.Mode", refKind: .enum, jsTypeOverride: .string))
  }

  @Test
  func `Fills each module class's JS name from its shared object`() throws {
    let surface = try resolvedSurface(
      """
      @SharedObject("Database")
      final class NativeDatabase: SharedObject {}
      @SharedObject
      final class NativeStatement: SharedObject {}
      @Record struct Options { var name: String }

      @ExpoModule(classes: [NativeDatabase.self, Store.NativeStatement.self, Options.self, Missing.self])
      final class M {}
      """
    )

    #expect(
      surface.modules.first?.classes == [
        // The `@SharedObject` override is the member name JS reads.
        ExportedClass(name: "NativeDatabase", jsName: "Database"),
        // A qualifier the scan doesn't declare is dropped, and the class takes the declaration's name.
        ExportedClass(name: "NativeStatement", jsName: "NativeStatement"),
        // Only a shared object has a JS name; a record or an unscanned class has none.
        ExportedClass(name: "Options", jsName: nil),
        ExportedClass(name: "Missing", jsName: nil),
      ]
    )
  }

  @Test
  func `A ref to a @JSClass class has the class kind, and a module class takes its JS name`() throws {
    let surface = try resolvedSurface(
      """
      @JSClass("JSShape")
      final class Shape {}

      @ExpoModule(classes: [Shape.self])
      final class M {
        @JS
        func area(of shape: Shape) -> Double { 0 }
      }
      """
    )

    #expect(surface.modules.first?.classes == [ExportedClass(name: "Shape", jsName: "JSShape")])
    let parameter = try #require(surface.modules.first?.functions.first?.parameters.first)
    #expect(parameter.type == .ref(name: "Shape", refKind: .class))
  }
}

@Suite("Inherited shared object members")
struct InheritedSharedObjectMembersTests {
  /// Runs a full `scanExports` over the given files, keyed by file name, and returns the surface. The
  /// members are merged in a whole-scan pass, so it can't be exercised through `SurfaceVisitor` alone.
  private func scannedSurface(_ files: [String: String]) throws -> ExportedSurface {
    return try scanned(files).exports
  }

  /// Runs a full `scanExports` over the given files, keyed by file name, and returns the result.
  private func scanned(_ files: [String: String]) throws -> ScanExportsResult {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "scanner-inheritance-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: root) }
    for (name, source) in files {
      try source.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    return scanExports(paths: [root.path])
  }

  private func sharedObject(_ name: String, in surface: ExportedSurface) throws -> ExportedJSClass {
    return try #require(surface.sharedObjects.first { $0.name == name })
  }

  @Test
  func
    `A subclass reports the inherited members first, and its own functions and properties replace those with the same JS name`()
    throws
  {
    let surface = try scannedSurface([
      "Source.swift": """
      @SharedObject
      class ImageRef: SharedObject {
        @JS
        init(path: String) {}

        @JS
        func describe() -> String { "" }

        @JS
        func size() -> Int { 1 }

        @JS
        var path: String { "" }

        @JS
        static func clearCache() {}

        @Event
        var onLoad: () -> Void

        @Event
        var onError: (String) -> Void
      }

      @SharedObject
      final class Thumbnail: ImageRef {
        @JS
        var size: Int { 2 }

        @JS
        func scale() -> Double { 0.5 }

        @JS
        static func describe() -> String { "" }

        @Event("error")
        var onFailure: (Int) -> Void
      }
      """
    ])

    let thumbnail = try sharedObject("Thumbnail", in: surface)
    // `size` becomes a property; the static `describe` doesn't replace the instance one.
    #expect(thumbnail.functions.map(\.jsName) == ["describe", "clearCache", "scale", "describe"])
    #expect(thumbnail.functions.map(\.isStatic) == [false, true, false, true])
    #expect(thumbnail.properties.map(\.jsName) == ["path", "size"])
    // Both `error` events are sent, so both are kept, with their payloads.
    #expect(thumbnail.events.map(\.jsName) == ["load", "error", "error"])
    #expect(thumbnail.events.map(\.name) == ["onLoad", "onError", "onFailure"])
    #expect(thumbnail.events.last?.payload == .primitive(name: "Int", jsType: .number))
    #expect(thumbnail.initializer == nil)
    #expect(thumbnail.superclass == ExportedSuperclass(name: "ImageRef", jsName: "ImageRef"))
    #expect(thumbnail.functions.map(\.inheritedFrom) == ["ImageRef", "ImageRef", nil, nil])
    #expect(thumbnail.properties.map(\.inheritedFrom) == ["ImageRef", nil])
    #expect(thumbnail.events.map(\.inheritedFrom) == ["ImageRef", "ImageRef", nil])

    // The superclass itself doesn't change.
    let imageRef = try sharedObject("ImageRef", in: surface)
    #expect(imageRef.functions.map(\.jsName) == ["describe", "size", "clearCache"])
    #expect(imageRef.functions.map(\.inheritedFrom) == [nil, nil, nil])
    #expect(imageRef.initializer != nil)
    #expect(imageRef.superclass == nil)
  }

  @Test
  func `A subclass member replaces an inherited one under the same symbol, and a symbol never replaces a name`() throws
  {
    let surface = try scannedSurface([
      "Source.swift": """
      @SharedObject
      class List: SharedObject {
        @JS(symbol: .iterator)
        func makeIterator() -> Int { 0 }

        @JS
        func iterator() -> Int { 0 }

        @JS(symbol: "app.id")
        var id: String { "" }
      }

      @SharedObject
      final class SortedList: List {
        @JS(symbol: .iterator)
        func makeSortedIterator() -> Int { 0 }

        @JS(symbol: .toStringTag)
        var tag: String { "" }
      }
      """
    ])

    let sortedList = try sharedObject("SortedList", in: surface)
    #expect(sortedList.functions.map(\.name) == ["iterator", "makeSortedIterator"])
    #expect(sortedList.functions.map(\.jsName) == ["iterator", nil])
    #expect(sortedList.properties.map(\.name) == ["id", "tag"])
    #expect(
      sortedList.properties.map(\.symbol) == [
        ExportedSymbol(kind: .registered, name: "app.id"),
        ExportedSymbol(kind: .wellKnown, name: "toStringTag"),
      ]
    )
  }

  @Test
  func `Members are inherited through the whole chain, across files and from a nested superclass`() throws {
    let surface = try scannedSurface([
      "Base.swift": """
      enum Media {
        @SharedObject
        class Base: SharedObject {
          @JS
          func base() {}
        }
      }
      """,
      "Middle.swift": """
      extension Media {
        @SharedObject
        class Middle: Base {
          @JS
          func middle() {}
        }
      }
      """,
      "Leaf.swift": """
      @SharedObject
      final class Leaf: Media.Middle {
        @JS
        func leaf() {}
      }
      """,
    ])

    let middle = try sharedObject("Media.Middle", in: surface)
    #expect(middle.functions.map(\.jsName) == ["base", "middle"])
    #expect(middle.superclass == ExportedSuperclass(name: "Media.Base", jsName: "Base"))
    let leaf = try sharedObject("Leaf", in: surface)
    #expect(leaf.functions.map(\.jsName) == ["base", "middle", "leaf"])
    // Each inherited member names the class that declares it.
    #expect(leaf.functions.map(\.inheritedFrom) == ["Media.Base", "Media.Middle", nil])
    #expect(leaf.superclass == ExportedSuperclass(name: "Media.Middle", jsName: "Middle"))
  }

  @Test
  func `The superclass and the members come through classes without the macro, also from files without a macro`()
    throws
  {
    let result = try scanned([
      "Root.swift": """
      @SharedObject
      open class Root: SharedObject {
        @JS
        func root() {}

        @Event
        var onReady: () -> Void
      }
      """,
      // Neither of these files has a macro, so the pre-filter skips them. `Inner` is found first, and
      // names `Middle`, which is found next.
      "Inner.swift": """
      open class Inner: Middle {}
      """,
      "Middle.swift": """
      open class Middle: Root {}
      """,
      "Leaf.swift": """
      @SharedObject
      public final class Leaf: Inner {
        @JS
        func leaf() {}
      }
      """,
      "Unrelated.swift": """
      final class Unrelated: Base {}
      """,
    ])

    let leaf = try sharedObject("Leaf", in: result.exports)
    #expect(leaf.superclass == ExportedSuperclass(name: "Root", jsName: "Root"))
    #expect(leaf.functions.map(\.jsName) == ["root", "leaf"])
    #expect(leaf.functions.map(\.inheritedFrom) == ["Root", nil])
    #expect(leaf.events.map(\.inheritedFrom) == ["Root"])
    // `Root.swift` and `Leaf.swift`, then `Inner.swift` and `Middle.swift`. No shared object leads to
    // `Unrelated.swift`.
    #expect(result.stats.filesScanned == 5)
    #expect(result.stats.filesParsed == 4)
  }

  @Test
  func
    `A chain that ends at the base class through a class without the macro has no superclass and keeps its sharedRef`()
    throws
  {
    let surface = try scannedSurface([
      "Bases.swift": """
      class ImageBase: SharedRef<UIImage> {
        override var nativeRefType: String { "image" }
      }

      class PlainBase: SharedObject {}
      """,
      "Source.swift": """
      @SharedObject
      final class Photo: ImageBase {}

      @SharedObject
      final class Icon: ImageBase {
        override var nativeRefType: String { "icon" }
      }

      @SharedObject
      final class Item: PlainBase {}
      """,
    ])

    let photo = try sharedObject("Photo", in: surface)
    #expect(photo.superclass == nil)
    #expect(photo.sharedRef == ExportedSharedRef(native: .ref(name: "UIImage"), nativeRefType: "image"))
    #expect(
      try sharedObject("Icon", in: surface).sharedRef
        == ExportedSharedRef(native: .ref(name: "UIImage"), nativeRefType: "icon")
    )
    let item = try sharedObject("Item", in: surface)
    #expect(item.superclass == nil)
    #expect(item.sharedRef == nil)
  }

  @Test
  func `A superclass that the scan doesn't declare is reported by its spelling, without a JS name`() throws {
    let surface = try scannedSurface([
      "Source.swift": """
      @SharedObject
      final class Thumbnail: ImageRef {}

      @SharedObject
      final class Nested: Media.Remote {}

      class Local: Remote {}

      @SharedObject
      final class FromLocal: Local {}

      class Ping: Pong {}
      class Pong: Ping {}

      @SharedObject
      final class InCycle: Ping {}
      """
    ])

    #expect(try sharedObject("Thumbnail", in: surface).superclass == ExportedSuperclass(name: "ImageRef", jsName: nil))
    #expect(try sharedObject("Nested", in: surface).superclass == ExportedSuperclass(name: "Media.Remote", jsName: nil))
    // The spelling is the one that the class without the macro names.
    #expect(try sharedObject("FromLocal", in: surface).superclass == ExportedSuperclass(name: "Remote", jsName: nil))
    // A cycle of classes without the macro ends where it comes back.
    #expect(try sharedObject("InCycle", in: surface).superclass == ExportedSuperclass(name: "Ping", jsName: nil))
  }

  @Test
  func `A class without the macro in #if branches leads each platform to the superclass of its branch`()
    throws
  {
    let surface = try scannedSurface([
      "Source.swift": """
      @SharedObject
      class IOSRoot: SharedObject {
        @JS
        func ios() {}
      }

      @SharedObject
      class OtherRoot: SharedObject {
        @JS
        func other() {}
      }

      #if os(iOS)
      class Middle: IOSRoot {}
      #else
      class Middle: OtherRoot {}
      #endif

      #if os(tvOS)
      @SharedObject
      final class TVLeaf: Middle {}
      #endif

      @SharedObject
      final class Leaf: Middle {}
      """
    ])

    // Every platform of `TVLeaf` leads to `OtherRoot`.
    let tvLeaf = try sharedObject("TVLeaf", in: surface)
    #expect(tvLeaf.superclass == ExportedSuperclass(name: "OtherRoot", jsName: "OtherRoot"))
    #expect(tvLeaf.functions.map(\.jsName) == ["other"])

    // `Leaf` inherits from `IOSRoot` on iOS and from `OtherRoot` elsewhere, so `superclass` is the name it
    // writes, and each inherited member has only the platforms that lead to its class.
    let leaf = try sharedObject("Leaf", in: surface)
    #expect(leaf.superclass == ExportedSuperclass(name: "Middle", jsName: nil))
    #expect(leaf.functions.map(\.jsName) == ["ios", "other"])
    #expect(leaf.functions.map(\.inheritedFrom) == ["IOSRoot", "OtherRoot"])
    #expect(
      leaf.functions.map { $0.platforms.map(\.name) } == [["iOS"], ["macOS", "tvOS", "watchOS", "visionOS"]]
    )
  }

  @Test
  func `A qualified superclass in a file without a macro is found before its name is looked up without the qualifier`()
    throws
  {
    let result = try scanned([
      "Source.swift": """
      @SharedObject
      class Root: SharedObject {
        @JS
        func root() {}
      }

      class Base: Root {}

      @SharedObject
      final class Leaf: Media.Base {}

      @SharedObject
      final class FromModule: ExpoKit.Root {}
      """,
      "Media.swift": """
      enum Media {}

      extension Media {
        class Base: SharedObject {}
      }
      """,
    ])

    // `Media.Base` is the class in `Media.swift`, not the `Base` at file scope, so nothing is inherited.
    let leaf = try sharedObject("Leaf", in: result.exports)
    #expect(leaf.superclass == nil)
    #expect(leaf.functions.isEmpty)
    #expect(result.stats.filesParsed == 2)
    // The scan declares no `ExpoKit`, so the name is looked up without it, as a module qualifier.
    let fromModule = try sharedObject("FromModule", in: result.exports)
    #expect(fromModule.superclass == ExportedSuperclass(name: "Root", jsName: "Root"))
    #expect(fromModule.functions.map(\.jsName) == ["root"])
  }

  @Test
  func `Class names in a file without a macro are read without a parse`() {
    let names = declaredClassNames(
      in: """
        public final class Leaf: Base {}
        open class `Type` {}
        @objc(Foo) class Bar: NSObject {
          class func make() {}
        }
        struct Subclassed {
          let classify = 1
        }
        """
    )
    // `func` comes from `class func`, which no lookup asks for.
    #expect(names == ["Leaf", "Type", "Bar", "func"])
  }

  @Test
  func `A superclass declared in #if branches contributes the members of each overlapping declaration`() throws {
    let surface = try scannedSurface([
      "Source.swift": """
      #if os(iOS)
      @SharedObject
      class Player: SharedObject {
        @JS
        func iosOnly() {}
      }
      #else
      @SharedObject
      class Player: SharedObject {
        @JS
        func otherOnly() {}
      }
      #endif

      @SharedObject
      final class VideoPlayer: Player {}

      #if os(tvOS)
      @SharedObject
      final class TVPlayer: Player {}
      #endif
      """
    ])

    let videoPlayer = try sharedObject("VideoPlayer", in: surface)
    #expect(videoPlayer.functions.map(\.jsName) == ["iosOnly", "otherOnly"])
    #expect(
      videoPlayer.functions.map { $0.platforms.map(\.name) } == [["iOS"], ["macOS", "tvOS", "watchOS", "visionOS"]]
    )
    // Only the `#else` declaration builds on tvOS.
    #expect(try sharedObject("TVPlayer", in: surface).functions.map(\.jsName) == ["otherOnly"])
  }

  @Test
  func `A superclass declared in #if branches gives each platform the JS name of the declaration that builds there`()
    throws
  {
    let surface = try scannedSurface([
      "Source.swift": """
      #if os(iOS)
      @SharedObject("IOSShape")
      class Shape: SharedObject {}
      #else
      @JSClass("OtherShape")
      open class Shape {}
      #endif

      #if os(iOS)
      @SharedObject
      final class IOSSquare: Shape {}
      #elseif os(tvOS)
      @JSClass
      final class TVSquare: Shape {}
      #endif

      @SharedObject
      final class Circle: Shape {}
      """
    ])

    #expect(
      try sharedObject("IOSSquare", in: surface).superclass == ExportedSuperclass(name: "Shape", jsName: "IOSShape")
    )
    let tvSquare = try #require(surface.classes.first { $0.name == "TVSquare" })
    #expect(tvSquare.superclass == ExportedSuperclass(name: "Shape", jsName: "OtherShape"))
    // `Circle` inherits from another declaration on iOS than elsewhere, so `superclass` has no JS name.
    #expect(try sharedObject("Circle", in: surface).superclass == ExportedSuperclass(name: "Shape", jsName: nil))
  }

  @Test
  func `Refs in an inherited member stay resolved from the superclass`() throws {
    let surface = try scannedSurface([
      "Source.swift": """
      @SharedObject
      class Player: SharedObject {
        @Record
        struct Options {
          var loop: Bool
        }

        @JS
        func play(options: Options) {}
      }

      @SharedObject
      final class VideoPlayer: Player {}
      """
    ])

    let play = try #require(try sharedObject("VideoPlayer", in: surface).functions.first)
    #expect(play.parameters.map(\.type) == [.ref(name: "Player.Options", refKind: .record)])
  }

  @Test
  func `A subclass of a SharedRef subclass reports its sharedRef, with its own nativeRefType override`() throws {
    let surface = try scannedSurface([
      "Source.swift": """
      @SharedObject
      class ImageRef: SharedRef<UIImage> {
        override var nativeRefType: String { "image" }
      }

      @SharedObject
      final class Thumbnail: ImageRef {}

      @SharedObject
      final class Icon: ImageRef {
        override var nativeRefType: String { "icon" }
      }
      """
    ])

    #expect(
      try sharedObject("Thumbnail", in: surface).sharedRef
        == ExportedSharedRef(native: .ref(name: "UIImage"), nativeRefType: "image")
    )
    #expect(
      try sharedObject("Icon", in: surface).sharedRef
        == ExportedSharedRef(native: .ref(name: "UIImage"), nativeRefType: "icon")
    )
  }

  @Test
  func `Nothing is inherited from a class without the macro, a protocol or a cycle`() throws {
    let surface = try scannedSurface([
      "Source.swift": """
      class Plain: SharedObject {
        @JS
        func hidden() {}
      }

      @SharedObject
      final class FromPlain: Plain {
        @JS
        func own() {}
      }

      @SharedObject
      final class FromProtocol: Sendable {
        @JS
        func own() {}
      }

      @SharedObject
      final class FromOtherProtocol: CustomStringConvertible {}

      @SharedObject
      final class FromAnySharedObject: AnySharedObject {}

      @SharedObject
      class A: B {
        @JS
        func a() {}
      }

      @SharedObject
      class B: A {
        @JS
        func b() {}
      }
      """
    ])

    // `Plain` has no macro, so its `@JS` members aren't bound, and the chain ends at `SharedObject`.
    let fromPlain = try sharedObject("FromPlain", in: surface)
    #expect(fromPlain.functions.map(\.jsName) == ["own"])
    #expect(fromPlain.superclass == nil)
    // `Sendable` is a protocol, which ends the chain.
    let fromProtocol = try sharedObject("FromProtocol", in: surface)
    #expect(fromProtocol.functions.map(\.jsName) == ["own"])
    #expect(fromProtocol.superclass == nil)
    // The scan can't tell another protocol from a class in another package.
    #expect(
      try sharedObject("FromOtherProtocol", in: surface).superclass
        == ExportedSuperclass(name: "CustomStringConvertible", jsName: nil)
    )
    // `AnySharedObject` is the protocol of the shared objects, so the chain ends there, as at `SharedObject`.
    #expect(try sharedObject("FromAnySharedObject", in: surface).superclass == nil)
    let a = try sharedObject("A", in: surface)
    #expect(a.functions.map(\.jsName) == ["b", "a"])
    #expect(a.superclass == ExportedSuperclass(name: "B", jsName: "B"))
    let b = try sharedObject("B", in: surface)
    #expect(b.functions.map(\.jsName) == ["a", "b"])
    #expect(b.superclass == ExportedSuperclass(name: "A", jsName: "A"))
  }

  @Test
  func `A @JSClass chain resolves like a shared object chain, and a shared object can extend a @JSClass class`() throws
  {
    let surface = try scannedSurface([
      "Source.swift": """
      @JSClass
      open class Shape {
        @JS
        func area() -> Double { 0 }
      }

      open class Polygon: Shape {}

      @JSClass("JSSquare")
      final class Square: Polygon {
        @JS
        func side() -> Double { 1 }
      }

      @JSClass
      final class Declared: AnyJavaScriptClass {}

      @JSClass
      final class OnObject: NSObject {}

      @JSClass
      final class Point: Sendable {}

      @SharedObject
      final class Store: Shape {
        @JS
        func load() {}
      }
      """
    ])

    func jsClass(_ name: String) throws -> ExportedJSClass {
      return try #require(surface.classes.first { $0.name == name })
    }
    // A root has no superclass, also when it names the protocol.
    #expect(try jsClass("Shape").superclass == nil)
    #expect(try jsClass("Declared").superclass == nil)
    // The chain goes on through `Polygon`, which has no macro.
    let square = try jsClass("Square")
    #expect(square.superclass == ExportedSuperclass(name: "Shape", jsName: "Shape"))
    #expect(square.functions.map(\.jsName) == ["area", "side"])
    #expect(square.functions.map(\.inheritedFrom) == ["Shape", nil])
    // The scan can't tell a class in another package from a protocol, as for a shared object.
    #expect(try jsClass("OnObject").superclass == ExportedSuperclass(name: "NSObject", jsName: nil))
    // `Sendable` is a protocol, so it isn't a superclass.
    #expect(try jsClass("Point").superclass == nil)
    // A `@SharedObject` class can name a `@JSClass` class as its superclass.
    let store = try #require(surface.sharedObjects.first { $0.name == "Store" })
    #expect(store.superclass == ExportedSuperclass(name: "Shape", jsName: "Shape"))
    #expect(store.functions.map(\.jsName) == ["area", "load"])
    #expect(store.functions.map(\.inheritedFrom) == ["Shape", nil])
  }

  @Test
  func `The superclass is encoded with its name and JS name, and only an inherited member has inheritedFrom`() throws {
    let surface = try scannedSurface([
      "Source.swift": """
      @SharedObject
      class Base: SharedObject {
        @JS
        func base() {}
      }

      @SharedObject
      final class Sub: Base {
        @JS
        func own() {}
      }

      @SharedObject
      final class Far: Remote {}
      """
    ])

    func encoded(_ name: String) throws -> [String: Any] {
      let data = try JSONEncoder().encode(try sharedObject(name, in: surface))
      return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    let sub = try encoded("Sub")
    #expect(sub["superclass"] as? [String: String] == ["name": "Base", "jsName": "Base"])
    #expect(sub["declaredSuperclass"] == nil)
    #expect(sub["ownNativeRefType"] == nil)
    let functions = try #require(sub["functions"] as? [[String: Any]])
    #expect(functions.map { $0["inheritedFrom"] as? String } == ["Base", nil])
    #expect(functions.map { $0.keys.contains("inheritedFrom") } == [true, false])

    #expect(try encoded("Base")["superclass"] == nil)
    #expect(try encoded("Far")["superclass"] as? [String: String] == ["name": "Remote"])
  }
}

@Suite("Exports surface: scanner parity and extensions")
struct ScannerParityTests {
  private func withTree(_ files: [String: String], _ body: (URL) throws -> Void) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "exports-parity-\(ProcessInfo.processInfo.globallyUniqueString)"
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
  func `Unwraps attributes, parentheses, and compositions in inherits and rawValueType`() throws {
    let visitor = surface(
      """
      enum AttributedStatus: String, nonisolated Enumerable {
        case ok
      }

      enum PreconcurrencyStatus: Int, @preconcurrency Enumerable {
        case one = 1
      }

      enum ComposedStatus: String, (Enumerable & Sendable) {
        case ready
      }

      enum BareNonisolated: nonisolated Enumerable {
        case none
      }

      enum BareUncheckedSendable: @unchecked Sendable, Enumerable {
        case none
      }

      enum BareComposed: Codable & Enumerable {
        case none
      }
      """
    )
    let byName = Dictionary(uniqueKeysWithValues: visitor.enums.map { ($0.name, $0) })
    #expect(byName["AttributedStatus"]?.rawType == .primitive(name: "String", jsType: .string))
    #expect(byName["PreconcurrencyStatus"]?.rawType == .primitive(name: "Int", jsType: .number))
    #expect(byName["ComposedStatus"]?.rawType == .primitive(name: "String", jsType: .string))
    #expect(byName["BareNonisolated"]?.rawType == nil)
    #expect(byName["BareUncheckedSendable"]?.rawType == nil)
    #expect(byName["BareComposed"]?.rawType == nil)
  }

  @Test
  func `Recomputes parameter optionality and strips backticks for tuple type aliases`() throws {
    let visitor = surface(
      """
      @ExpoModule
      public final class GeoModule: Module {
        typealias MaybePoint = (x: Double, y: Double)?
        typealias `default` = (Int, String)

        @JS
        func pin(_ point: MaybePoint, _ pair: `default`) {}
      }
      """
    )
    let function = try #require(visitor.modules.first?.functions.first)
    #expect(function.parameters.count == 2)
    #expect(function.parameters[0].isOptional == true)
    #expect(
      function.parameters[0].type
        == .optional(
          wrapped: .object(
            properties: [
              TypeNodeProperty(name: "x", type: .primitive(name: "Double", jsType: .number)),
              TypeNodeProperty(name: "y", type: .primitive(name: "Double", jsType: .number)),
            ],
            name: nil
          )
        )
    )
    #expect(function.parameters[1].isOptional == false)
    #expect(
      function.parameters[1].type
        == .tuple(
          elements: [
            .primitive(name: "Int", jsType: .number),
            .primitive(name: "String", jsType: .string),
          ],
          name: "GeoModule.default"
        )
    )
  }

  @Test
  func `Collects @Event declarations in extensions across files, resolves payload refs, and inherits them`() throws {
    try withTree([
      "Module.swift": """
      @ExpoModule
      public final class PlayerModule: Module {
        @Record
        struct State {
          var playing: Bool = false
        }

        @Event
        var onReady: () -> Void
      }

      @SharedObject
      open class BasePlayer: SharedObject {}

      @SharedObject
      public final class VideoPlayer: BasePlayer {}
      """,
      "Module+Events.swift": """
      extension PlayerModule {
        @Event
        var onStateChange: (State) -> Void

        #if os(iOS)
        @Event(.inline)
        var onInterruption: () -> Void
        #endif
      }

      extension BasePlayer {
        @Event
        var onProgress: (Double) -> Void
      }
      """,
    ]) { root in
      let result = scanExports(paths: [root.path])
      let module = try #require(result.exports.modules.first { $0.name == "PlayerModule" })
      #expect(module.events.map(\.jsName) == ["ready", "stateChange", "interruption"])
      #expect(module.events[1].payload == .ref(name: "PlayerModule.State", refKind: .record))
      #expect(module.events[2].dispatch == .inline)
      #expect(module.events[2].platforms.map(\.name) == ["iOS"])

      let base = try #require(result.exports.sharedObjects.first { $0.name == "BasePlayer" })
      #expect(base.events.map(\.jsName) == ["progress"])
      let sub = try #require(result.exports.sharedObjects.first { $0.name == "VideoPlayer" })
      #expect(sub.events.map(\.jsName) == ["progress"])
      #expect(sub.events.first?.inheritedFrom == "BasePlayer")
    }
  }

  @Test
  func `Intersects extension @Event platforms with #if-split target declarations`() throws {
    try withTree([
      "Split.swift": """
      #if os(iOS)
      @ExpoModule
      public final class SplitModule: Module {}
      #else
      @ExpoModule
      public final class SplitModule: Module {}
      #endif
      """,
      "Split+Events.swift": """
      extension SplitModule {
        @Event
        var onTick: () -> Void

        #if os(iOS)
        @Event
        var onHaptic: () -> Void
        #endif
      }
      """,
    ]) { root in
      let result = scanExports(paths: [root.path])
      let modules = result.exports.modules.filter { $0.name == "SplitModule" }
      #expect(modules.count == 2)
      #expect(modules[0].events.map(\.jsName) == ["tick", "haptic"])
      #expect(modules[0].events[0].platforms.map(\.name) == ["iOS"])
      #expect(modules[1].events.map(\.jsName) == ["tick"])
      #expect(modules[1].events[0].platforms.map(\.name) == ["macOS", "tvOS", "watchOS", "visionOS"])
    }
  }

  @Test
  func `Strips backticks from MemberTypeSyntax refs and @ExpoModule classes arguments`() throws {
    try withTree([
      "Backticks.swift": """
      enum `Outer` {
        @Record
        struct `Default` {
          var value: `Swift`.`String` = ""
        }
      }

      @SharedObject("JSDefault")
      public final class `default`: SharedObject {}

      @ExpoModule(classes: [`default`.self])
      public final class MyModule: Module {
        @JS
        func read(_ input: `Outer`.`Default`) -> `Outer`.`Default` { input }
      }
      """
    ]) { root in
      let result = scanExports(paths: [root.path])
      let module = try #require(result.exports.modules.first)
      #expect(module.classes == [ExportedClass(name: "default", jsName: "JSDefault")])
      let function = try #require(module.functions.first)
      #expect(function.parameters.first?.type == .ref(name: "Outer.Default", refKind: .record))
      #expect(function.returns == .ref(name: "Outer.Default", refKind: .record))
      let record = try #require(result.exports.records.first)
      #expect(record.properties.first?.type == .primitive(name: "String", jsType: .string))
    }
  }

  @Test
  func `Finds plain superclass declarations with UTF-8 BOM and comments after class`() throws {
    let bom = String(decoding: utf8ByteOrderMark, as: UTF8.self)
    #expect(declaredClassNames(in: bom + "class BomBase {}") == ["BomBase"])
    #expect(declaredClassNames(in: "open class /* note */ CommentBase {}") == ["CommentBase"])
    #expect(declaredClassNames(in: "class/* outer /* nested */ */NestedCommentBase {}") == ["NestedCommentBase"])
    #expect(declaredClassNames(in: "class // line comment\n  LineCommentBase {}") == ["LineCommentBase"])
    #expect(
      declaredClassNames(
        in: """
          /// A base class
          /// for media playback.
          class DocCommentedBase: SharedObject {}
          """
      ).contains("DocCommentedBase")
    )
    #expect(
      declaredClassNames(
        in: """
          // Note: class /* starts a block comment
          class AfterUnclosedComment {}
          """
      ).contains("AfterUnclosedComment")
    )
    #expect(
      declaredClassNames(
        in: """
          // class /* mentions block comment start
          class BetweenCommentTokens {}
          // closes with */
          """
      ).contains("BetweenCommentTokens")
    )

    try withTree([
      "Base.swift": """
      @SharedObject
      open class Root: SharedObject {
        @JS func ping() {}
      }
      """,
      "Middle.swift": bom + "class /* helper */ Middle: Root {}\n",
      "Sub.swift": """
      @SharedObject
      public final class Leaf: Middle {}
      """,
    ]) { root in
      let result = scanExports(paths: [root.path])
      let leaf = try #require(result.exports.sharedObjects.first { $0.name == "Leaf" })
      #expect(leaf.superclass == ExportedSuperclass(name: "Root", jsName: "Root"))
      #expect(leaf.functions.map(\.jsName) == ["ping"])
    }
  }

  @Test
  func `Ignores @ExpoModule and @SharedObject on structs and invalid @Event shapes`() throws {
    let visitor = surface(
      """
      @ExpoModule
      struct NotAModule {
        @JS func f() {}
      }

      @SharedObject
      struct NotASharedObject {
        @JS func g() {}
      }

      @ExpoModule
      public final class EventsModule: Module {
        @Event var onA, onB: () -> Void
        @Event(.inline, .blocking) var onConflict: () -> Void
        @Event var onClosurePayload: (() -> Void) -> Void
        @Event var onNestedClosurePayload: ([(Int) -> Void]) -> Void
        @Event var onGood: (Int) -> Void
      }
      """
    )
    #expect(visitor.sharedObjects.isEmpty)
    #expect(visitor.modules.map(\.name) == ["EventsModule"])
    #expect(visitor.modules.first?.events.map(\.name) == ["onGood"])
  }

  @Test
  func `Deduplicates overlapping input paths in scanExports`() throws {
    try withTree([
      "Module.swift": "@ExpoModule\npublic final class SingleModule: Module {}\n"
    ]) { root in
      let file = root.appendingPathComponent("Module.swift").path
      let result = scanExports(paths: [root.path, file])
      #expect(result.exports.modules.map(\.name) == ["SingleModule"])
      #expect(result.stats.filesScanned == 1)
    }
  }

  @Test
  func `Reports @MainActor @SharedObject and ViewState functions as async and skips invalid main-actor members`() throws
  {
    let visitor = surface(
      """
      @MainActor
      @SharedObject
      public final class TextFieldState: ViewState<TextFieldProps> {
        @JS init() {}
        @JS static func ignoredStatic() -> Int { 0 }
        @JS static var ignoredStaticVar: Int { 0 }
        @Event var onIgnoredEvent: (String) -> Void
        @JS var note: String = ""
        @JS @MainActor var badProp: Int { 0 }
        @JS func focus() {}
        @JS func withRuntime(in runtime: borrowing JavaScriptRuntime) {}
        @JS nonisolated func ping() -> String { "pong" }
        @JS @JavaScriptActor func info(in runtime: borrowing JavaScriptRuntime) -> String { note }
        @JS func scriptSync() -> Int { #script("return 1;") }
      }
      """
    )
    let state = try #require(visitor.sharedObjects.first)
    #expect(state.declaredSuperclass == nil)
    #expect(state.initializer == nil)
    #expect(state.events.isEmpty)
    #expect(state.properties.map(\.name) == ["note"])
    #expect(state.functions.map(\.name) == ["focus", "ping", "info", "scriptSync"])
    #expect(state.functions.map(\.isAsync) == [true, false, false, false])
  }

  @Test
  func `Copies instance functions and properties of a SwiftUI view's ViewState subclass (including inherited members)`()
    throws
  {
    try withTree([
      "Field.swift": """
      @Record
      public struct Selection {
        var start: Int
        var end: Int
      }

      @ViewProps
      public struct FieldProps {
        var text: String = ""
      }

      @MainActor
      @SharedObject
      open class BaseFieldState: ViewState<FieldProps> {
        @JS func focus() {}
        @JS var sharedNote: String = ""
      }

      @MainActor
      @SharedObject
      public final class FieldState: BaseFieldState {
        @JS func setSelection(_ range: Selection) -> Selection { range }
        @JS nonisolated func currentKind() -> String { "field" }
        @JS static func helper() {}
        @JS static var version: Int { 1 }
      }

      @ExpoView<FieldProps, FieldState>
      public struct FieldView: View {
        public var body: some View { EmptyView() }
      }

      @ExpoView<FieldProps>
      public struct PlainView: View {
        public var body: some View { EmptyView() }
      }
      """
    ]) { root in
      let exports = scanExports(paths: [root.path]).exports
      let fieldView = try #require(exports.views.first { $0.name == "FieldView" })
      #expect(fieldView.functions.map(\.name) == ["focus", "setSelection", "currentKind"])
      #expect(fieldView.functions.map(\.isAsync) == [true, true, false])
      #expect(fieldView.functions.allSatisfy { $0.inheritedFrom == nil && !$0.isStatic })
      #expect(fieldView.functions[1].returns == .ref(name: "Selection", refKind: .record))
      #expect(fieldView.properties.map(\.name) == ["sharedNote"])
      #expect(fieldView.properties.allSatisfy { $0.inheritedFrom == nil && !$0.isStatic })

      let plainView = try #require(exports.views.first { $0.name == "PlainView" })
      #expect(plainView.functions.isEmpty)
      #expect(plainView.properties.isEmpty)
    }
  }

  @Test
  func `Resolves a SwiftUI view's plain ViewState subclass without @SharedObject across files`() throws {
    try withTree([
      "BaseState.swift": """
      @ViewProps
      public struct NoteProps {
        var text: String = ""
      }

      @MainActor
      @SharedObject
      open class BaseNoteState: ViewState<NoteProps> {
        @JS var label: String = ""
        @JS func focus() {}
        @JS nonisolated func kind() -> String { "note" }
      }
      """,
      // No macro attribute here, so the pre-filter skips this file until `plainClassesDeclaringSuperclasses`
      // discovers it through `NoteView`'s `stateTypeLookupName`.
      "PlainNoteState.swift": """
      public final class NoteFieldState: BaseNoteState {}
      """,
      "NoteView.swift": """
      @ExpoView<NoteProps, NoteFieldState>
      public struct NoteFieldView: View {
        public var body: some View { EmptyView() }
      }
      """,
    ]) { root in
      let exports = scanExports(paths: [root.path]).exports
      let view = try #require(exports.views.first { $0.name == "NoteFieldView" })
      #expect(view.functions.map(\.name) == ["focus", "kind"])
      #expect(view.functions.map(\.isAsync) == [true, false])
      #expect(view.functions.allSatisfy { $0.inheritedFrom == nil })
      #expect(view.properties.map(\.name) == ["label"])
      #expect(view.properties.allSatisfy { $0.inheritedFrom == nil })
    }
  }
}
