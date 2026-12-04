import ExpoModulesMacrosCore
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let scriptMacroSpecs: [String: MacroSpec] = [
  "JS": MacroSpec(type: JSMacro.self),
  "script": MacroSpec(type: ScriptMacro.self),
  "ExpoModule": MacroSpec(type: ExpoModuleMacro.self, conformances: ["AnyModule"]),
  "SharedObject": MacroSpec(type: SharedObjectMacro.self),
  "JSClass": MacroSpec(
    type: JSClassMacro.self,
    conformances: ["AnyJavaScriptClass", "AnySharedObject", "JavaScriptDecodable"]
  ),
]

/// Only `#script`, for its diagnostics. A class macro that adds an attribute to a member makes the macro
/// system rebuild the member, and `assertMacroExpansion` then reports the positions of the diagnostics of
/// `#script` in the rebuilt member. `expand` maps them to the file (see `ExpandTests`). The attributes of
/// the classes and members stay in the source, so the lexical context of `#script` still shows them.
private let scriptOnlySpecs: [String: MacroSpec] = [
  "script": MacroSpec(type: ScriptMacro.self)
]

/// Only `@JS`, for its diagnostics on a member written in JavaScript, at the top level, where no class
/// macro rebuilds the declaration (see `JSRuntimeParameterTests`). `#script` stays in the source.
private let jsOnlySpecs: [String: MacroSpec] = [
  "JS": MacroSpec(type: JSMacro.self)
]

private func assertExpansion(
  _ original: String,
  expandedSource expected: String,
  diagnostics: [DiagnosticSpec] = [],
  macroSpecs: [String: MacroSpec] = scriptMacroSpecs,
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
    indentationWidth: .spaces(2),
    failureHandler: recordIssue,
    fileID: fileID,
    filePath: filePath,
    line: line,
    column: column
  )
}

private let outsideBindingClassMessage =
  "#script works only in a @JS member of an @ExpoModule, @SharedObject or @JSClass class, whose macro binds the script to JavaScript"

private let placementMessage =
  "#script must be the only statement of the body of a @JS function, or of the getter or setter of a @JS property. The script replaces the whole member in JavaScript, so the member can't run Swift code too"

private let unsupportedDeclarationMessage =
  "#script works only in a @JS function or property: the class macro binds no other declaration to JavaScript"

@Suite("#script")
struct ScriptMacroTests {
  @Test
  func `Shared object members written in JavaScript bind the functions that their scripts evaluate to`() {
    assertExpansion(
      #"""
      @SharedObject
      public final class Playlist: SharedObject {
        @JS
        var titles: [String] { [] }

        /// Joins the titles with the separator.
        @JS
        func format(separator: String) -> String {
          #script("""
            const titles = this.titles;
            return titles.join(separator); // A comment at the end.
            """)
        }

        @JS(symbol: .iterator)
        func makeIterator() -> JavaScriptObject {
          #script("return this.titles[Symbol.iterator]();")
        }

        @JS(symbol: .toStringTag)
        var tag: String {
          #script("return 'Playlist';")
        }

        @JS
        var volume: Double {
          get { #script("return this._volume ?? 1;") }
          set(level) { #script("this._volume = level;") }
        }

        @JS
        static func make() -> Playlist {
          #script("return new this();")
        }
      }
      """#,
      expandedSource: #"""
        public final class Playlist: SharedObject {
          @JavaScriptActor
          var titles: [String] { [] }

          /// Joins the titles with the separator.
          @available(*, unavailable, message: "'format(separator:)' is implemented in JavaScript")
          func format(separator: String) -> String {
            fatalError("'format(separator:)' is implemented in JavaScript")
          }
          @available(*, unavailable, message: "'makeIterator()' is implemented in JavaScript")
          func makeIterator() -> JavaScriptObject {
            fatalError("'makeIterator()' is implemented in JavaScript")
          }
          @available(*, unavailable, message: "'tag' is implemented in JavaScript")
          var tag: String {
            fatalError("'tag' is implemented in JavaScript")
          }
          @available(*, unavailable, message: "'volume' is implemented in JavaScript")
          var volume: Double {
            get { fatalError("'volume' is implemented in JavaScript") }
            set(level) { fatalError("'volume' is implemented in JavaScript") }
          }
          @available(*, unavailable, message: "'make()' is implemented in JavaScript")
          static func make() -> Playlist {
            fatalError("'make()' is implemented in JavaScript")
          }

          nonisolated public override class var _jsName: String {
            "Playlist"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Playlist.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            try prototype.setProperty("format", value: runtime.eval(label: "Playlist.prototype.format", "({ \"format\": function (separator) { const titles = this.titles;\nreturn titles.join(separator); // A comment at the end.\n} })[\"format\"]"))
            try prototype.setProperty(JavaScriptPropNameID(runtime, symbol: JavaScriptSymbol.wellKnown(runtime, .iterator)), value: runtime.eval(label: "Playlist.prototype[Symbol.iterator]", "({ \"[Symbol.iterator]\": function () { return this.titles[Symbol.iterator]();\n} })[\"[Symbol.iterator]\"]"))
            let titlesDescriptor = runtime.createObject()
            titlesDescriptor.setProperty("enumerable", value: true)
            titlesDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Playlist.self)
              try [String].encode(_self.titles, into: result, in: runtime)
            }
            prototype.defineProperty("titles", descriptor: titlesDescriptor)
            let tagDescriptor = runtime.createObject()
            tagDescriptor.setProperty("enumerable", value: true)
            try tagDescriptor.setProperty("get", value: runtime.eval(label: "get Playlist.prototype[Symbol.toStringTag]", "({ \"get [Symbol.toStringTag]\": function () { return 'Playlist';\n} })[\"get [Symbol.toStringTag]\"]"))
            try prototype.defineProperty(JavaScriptSymbol.wellKnown(runtime, .toStringTag), descriptor: tagDescriptor)
            let volumeDescriptor = runtime.createObject()
            volumeDescriptor.setProperty("enumerable", value: true)
            try volumeDescriptor.setProperty("get", value: runtime.eval(label: "get Playlist.prototype.volume", "({ \"get volume\": function () { return this._volume ?? 1;\n} })[\"get volume\"]"))
            try volumeDescriptor.setProperty("set", value: runtime.eval(label: "set Playlist.prototype.volume", "({ \"set volume\": function (level) { this._volume = level;\n} })[\"set volume\"]"))
            prototype.defineProperty("volume", descriptor: volumeDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            try constructor.setProperty("make", value: runtime.eval(label: "Playlist.make", "({ \"make\": function () { return new this();\n} })[\"make\"]"))
          }
        }
        """#
    )
  }

  @Test
  func `Module members written in JavaScript bind on the module object, with labels that name the module`() {
    assertExpansion(
      """
      @ExpoModule("MathTools")
      public final class MathModule {
        @JS
        func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
          #script("return Math.min(Math.max(value, low), high);")
        }

        @JS(symbol: "app.describe")
        var label: String {
          get {
            #script("return 'MathTools';")
          }
        }
      }
      """,
      expandedSource: #"""
        public final class MathModule {
          @available(*, unavailable, message: "'clamp(_:_:_:)' is implemented in JavaScript")
          func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
            fatalError("'clamp(_:_:_:)' is implemented in JavaScript")
          }
          @available(*, unavailable, message: "'label' is implemented in JavaScript")
          var label: String {
            get {
              fatalError("'label' is implemented in JavaScript")
            }
          }

          nonisolated public static let _jsName = "MathTools"

          nonisolated(unsafe) public weak var appContext: AppContext?

          nonisolated public required init(appContext: AppContext) {
            self.appContext = appContext
          }

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            try object.setProperty("clamp", value: runtime.eval(label: "MathTools.clamp", "({ \"clamp\": function (value, low, high) { return Math.min(Math.max(value, low), high);\n} })[\"clamp\"]"))
            let labelDescriptor = runtime.createObject()
            labelDescriptor.setProperty("enumerable", value: true)
            try labelDescriptor.setProperty("get", value: runtime.eval(label: "get MathTools[app.describe]", "({ \"get [app.describe]\": function () { return 'MathTools';\n} })[\"get [app.describe]\"]"))
            try object.defineProperty(JavaScriptSymbol.for(runtime, "app.describe"), descriptor: labelDescriptor)
          }
        }

        extension MathModule: nonisolated AnyModule {
        }
        """#
    )
  }

  @Test
  func `JavaScript class members written in JavaScript bind next to a native constructor`() {
    assertExpansion(
      """
      @JSClass
      public final class Vector {
        @JS
        init() {}

        @JS("describe")
        func summary(prefix: String) -> String {
          #script("return prefix + this.constructor.name;")
        }

        @JS
        static var version: String {
          #script("return '1.0';")
        }
      }
      """,
      expandedSource: #"""
        public final class Vector {
          @JavaScriptActor
          init() {}
          @available(*, unavailable, message: "'summary(prefix:)' is implemented in JavaScript")
          func summary(prefix: String) -> String {
            fatalError("'summary(prefix:)' is implemented in JavaScript")
          }
          @available(*, unavailable, message: "'version' is implemented in JavaScript")
          static var version: String {
            fatalError("'version' is implemented in JavaScript")
          }

          nonisolated public class var _jsName: String {
            "Vector"
          }

          nonisolated public class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Vector.self
          }

          nonisolated public class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            nil
          }

          @JavaScriptActor
          public class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            try prototype.setProperty("describe", value: runtime.eval(label: "Vector.prototype.describe", "({ \"describe\": function (prefix) { return prefix + this.constructor.name;\n} })[\"describe\"]"))
          }

          @JavaScriptActor
          public class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let versionDescriptor = runtime.createObject()
            versionDescriptor.setProperty("enumerable", value: true)
            try versionDescriptor.setProperty("get", value: runtime.eval(label: "get Vector.version", "({ \"get version\": function () { return '1.0';\n} })[\"get version\"]"))
            constructor.defineProperty("version", descriptor: versionDescriptor)
          }

          @JavaScriptActor
          public class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 0 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Vector", received: arguments.count, required: 0, maximum: 0))
            }
            return Vector()
          }
        }

        extension Vector: nonisolated AnyJavaScriptClass, nonisolated JavaScriptDecodable {
        }
        """#
    )
  }

  @Test
  func `The evaluated function keeps the value of a raw string, an escape, a multi-line string and a JS name`() {
    assertExpansion(
      #"""
      @ExpoModule
      public final class Strings {
        @JS
        func quote(_ text: String) -> String {
          #script(#"return "\"" + text + "\"";"#)
        }

        @JS
        func letter() -> String {
          #script("return '\u{41}\t';")
        }

        @JS
        func lines() -> [String] {
          #script("""
            return [
              'a',
            ];
            """)
        }

        @JS(#"say "hi" \ ok"#)
        func greet() -> String {
          #script("return 'hi';")
        }

        @JS
        var prefix: String {
          get { #script("return this._prefix ?? '';") }
          set { #script("this._prefix = newValue;") }
        }
      }
      """#,
      expandedSource: #"""
        public final class Strings {
          @available(*, unavailable, message: "'quote(_:)' is implemented in JavaScript")
          func quote(_ text: String) -> String {
            fatalError("'quote(_:)' is implemented in JavaScript")
          }
          @available(*, unavailable, message: "'letter()' is implemented in JavaScript")
          func letter() -> String {
            fatalError("'letter()' is implemented in JavaScript")
          }
          @available(*, unavailable, message: "'lines()' is implemented in JavaScript")
          func lines() -> [String] {
            fatalError("'lines()' is implemented in JavaScript")
          }
          @available(*, unavailable, message: "'greet()' is implemented in JavaScript")
          func greet() -> String {
            fatalError("'greet()' is implemented in JavaScript")
          }
          @available(*, unavailable, message: "'prefix' is implemented in JavaScript")
          var prefix: String {
            get { fatalError("'prefix' is implemented in JavaScript") }
            set { fatalError("'prefix' is implemented in JavaScript") }
          }

          nonisolated public static let _jsName = "Strings"

          nonisolated(unsafe) public weak var appContext: AppContext?

          nonisolated public required init(appContext: AppContext) {
            self.appContext = appContext
          }

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            try object.setProperty("quote", value: runtime.eval(label: "Strings.quote", "({ \"quote\": function (text) { return \"\\\"\" + text + \"\\\"\";\n} })[\"quote\"]"))
            try object.setProperty("letter", value: runtime.eval(label: "Strings.letter", "({ \"letter\": function () { return 'A\t';\n} })[\"letter\"]"))
            try object.setProperty("lines", value: runtime.eval(label: "Strings.lines", "({ \"lines\": function () { return [\n  'a',\n];\n} })[\"lines\"]"))
            try object.setProperty("say \"hi\" \\ ok", value: runtime.eval(label: "Strings.say \"hi\" \\ ok", "({ \"say \\\"hi\\\" \\\\ ok\": function () { return 'hi';\n} })[\"say \\\"hi\\\" \\\\ ok\"]"))
            let prefixDescriptor = runtime.createObject()
            prefixDescriptor.setProperty("enumerable", value: true)
            try prefixDescriptor.setProperty("get", value: runtime.eval(label: "get Strings.prefix", "({ \"get prefix\": function () { return this._prefix ?? '';\n} })[\"get prefix\"]"))
            try prefixDescriptor.setProperty("set", value: runtime.eval(label: "set Strings.prefix", "({ \"set prefix\": function (newValue) { this._prefix = newValue;\n} })[\"set prefix\"]"))
            object.defineProperty("prefix", descriptor: prefixDescriptor)
          }
        }

        extension Strings: nonisolated AnyModule {
        }
        """#
    )
  }

  @Test
  func `#script reports a body that isn't a string literal`() {
    assertExpansion(
      """
      @ExpoModule
      public final class Tools {
        @JS
        func describe() -> String {
          #script(source)
        }
      }
      """,
      expandedSource: """
        @ExpoModule
        public final class Tools {
          @JS
          func describe() -> String {
            fatalError("'describe()' is implemented in JavaScript")
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "#script takes the JavaScript body as one string literal without interpolation: the class macro copies the body into the hook that binds the members, which runs without an instance",
          line: 5,
          column: 5
        )
      ],
      macroSpecs: scriptOnlySpecs
    )
  }

  @Test
  func `#script reports a use outside a binding class`() {
    assertExpansion(
      """
      @SharedObject
      public final class Shape: SharedObject {
        struct Nested {
          @JS
          func corners() -> Int {
            #script("return 0;")
          }
        }
      }

      extension Shape {
        @JS
        func sides() -> Int {
          #script("return 0;")
        }
      }

      struct Plain {
        @JS
        var area: Double {
          #script("return 0;")
        }
      }

      func area() -> Double {
        #script("return 0;")
      }
      """,
      expandedSource: """
        @SharedObject
        public final class Shape: SharedObject {
          struct Nested {
            @JS
            func corners() -> Int {
              fatalError("'corners()' is implemented in JavaScript")
            }
          }
        }

        extension Shape {
          @JS
          func sides() -> Int {
            fatalError("'sides()' is implemented in JavaScript")
          }
        }

        struct Plain {
          @JS
          var area: Double {
            fatalError("'area' is implemented in JavaScript")
          }
        }

        func area() -> Double {
          fatalError("'area()' is implemented in JavaScript")
        }
        """,
      diagnostics: [(6, 7), (14, 5), (21, 5), (26, 3)].map { position in
        DiagnosticSpec(message: outsideBindingClassMessage, line: position.0, column: position.1)
      },
      macroSpecs: scriptOnlySpecs
    )
  }

  @Test
  func `#script leaves a use in an @ExpoView class to the class macro`() {
    assertExpansion(
      """
      @ExpoView<PlayerProps>
      final class PlayerView: ExpoNativeView {
        @JS
        func title() -> String {
          #script("return 'Player';")
        }
      }
      """,
      expandedSource: """
        @ExpoView<PlayerProps>
        final class PlayerView: ExpoNativeView {
          @JS
          func title() -> String {
            fatalError("'title()' is implemented in JavaScript")
          }
        }
        """,
      macroSpecs: scriptOnlySpecs
    )
  }

  @Test
  func `#script doesn't report a use whose lexical context leaves out the member or the class`() throws {
    // The compiler of Xcode 26.4 passes a different lexical context for a getter or setter than Swift 6.4,
    // which passes the property. `#script` reports nothing that it can't see in every context, and the
    // class macros report the misuses in a binding class.
    let source = """
      @SharedObject
      public final class Shape: SharedObject {
        @JS
        var tag: String {
          get { #script("return 'Shape';") }
        }
      }
      """
    let tree = Parser.parse(source: source)
    let classDecl = try #require(tree.statements.first?.item.as(ClassDeclSyntax.self))
    let binding = try #require(classDecl.memberBlock.members.first?.decl.as(VariableDeclSyntax.self)?.bindings.first)
    guard case .accessors(let accessors) = binding.accessorBlock?.accessors, let getter = accessors.first,
      let item = getter.body?.statements.first,
      let script = Syntax(item.item).asProtocol(FreestandingMacroExpansionSyntax.self),
      let getterContext = getter.asMacroLexicalContext(),
      let classContext = classDecl.asMacroLexicalContext()
    else {
      Issue.record("The getter isn't in the parsed source")
      return
    }
    let lexicalContexts: [[Syntax]] = [[], [getterContext], [getterContext, classContext], [classContext]]
    for lexicalContext in lexicalContexts {
      let context = BasicMacroExpansionContext(lexicalContext: lexicalContext)
      let expansion = try ScriptMacro.expansion(of: script, in: context)
      #expect(context.diagnostics.isEmpty)
      #expect(expansion.description == #"fatalError("This member is implemented in JavaScript")"#)
    }
  }

  @Test
  func `Class macros report #script in an initializer, a property observer, a member without @JS and a closure`() {
    assertExpansion(
      """
      @JSClass
      public final class Shape {
        @JS
        init() {
          #script("return;")
        }

        @JS
        var sides: Int = 0 {
          didSet {
            #script("return;")
          }
        }

        func area() -> Double {
          #script("return 0;")
        }

        @JS
        func corners() -> [Int] {
          [1].map { _ in #script("return;") }
        }
      }
      """,
      expandedSource: """
        public final class Shape {
          @JavaScriptActor
          init() {
            fatalError("This member is implemented in JavaScript")
          }
          @JavaScriptActor
          var sides: Int = 0 {
            didSet {
              fatalError("'sides' is implemented in JavaScript")
            }
          }

          func area() -> Double {
            fatalError("'area()' is implemented in JavaScript")
          }
          @JavaScriptActor
          func corners() -> [Int] {
            [1].map { _ in fatalError("'corners()' is implemented in JavaScript") }
          }

          nonisolated public class var _jsName: String {
            "Shape"
          }

          nonisolated public class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Shape.self
          }

          nonisolated public class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            nil
          }

          @JavaScriptActor
          public class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 0 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Shape", received: arguments.count, required: 0, maximum: 0))
            }
            return Shape()
          }
        }

        extension Shape: nonisolated AnyJavaScriptClass, nonisolated JavaScriptDecodable {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "#script can't be the body of an initializer: JavaScript constructs an instance with the native initializer. Write a static @JS function in JavaScript instead",
          line: 5,
          column: 5
        ),
        DiagnosticSpec(
          message:
            "#script can't be in a property observer: a property with observers is stored. Make the property computed, with #script in its getter",
          line: 11,
          column: 7
        ),
        DiagnosticSpec(
          message:
            "#script works only in a @JS member: the class macro binds only the @JS members, so JavaScript wouldn't get this one. Add @JS to the member",
          line: 16,
          column: 5
        ),
        DiagnosticSpec(
          message:
            "#script can't be used in a closure. It must be the only statement of the body of a @JS function, or of the getter or setter of a @JS property",
          line: 21,
          column: 20
        ),
      ]
    )
  }

  @Test
  func
    `Class macros report #script next to other statements, as an initial value, next to a Swift accessor and with other bindings`()
  {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        func size() -> Int {
          print("size")
          #script("return 0;")
        }

        @JS
        let name: String = #script("return;")

        @JS
        var limit: Int {
          get { #script("return 1;") }
          set { print(newValue) }
        }

        @JS
        var first: Int { #script("return 1;") }, second: Int { 2 }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          func size() -> Int {
            print("size")
            fatalError("'size()' is implemented in JavaScript")
          }
          @JavaScriptActor
          let name: String = fatalError("'name' is implemented in JavaScript")
          @JavaScriptActor
          var limit: Int {
            get { fatalError("'limit' is implemented in JavaScript") }
            set { print(newValue) }
          }
          @JavaScriptActor
          var first: Int { fatalError("'first' is implemented in JavaScript") }, second: Int { 2 }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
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
        }
        """,
      diagnostics: [
        // swift-syntax reports a peer macro on a declaration with more than one binding first.
        DiagnosticSpec(message: "peer macro can only be applied to a single variable", line: 18, column: 3),
        DiagnosticSpec(message: placementMessage, line: 6, column: 5),
        DiagnosticSpec(
          message:
            "#script can't be the initial value of a stored property: Swift runs the initial value for each instance, and a stored property can't be unavailable in Swift. Make the property computed, such as 'var name: String { #script(\"return ...;\") }'",
          line: 10,
          column: 22
        ),
        DiagnosticSpec(
          message:
            "A @JS property written in JavaScript needs #script in both its getter and its setter: JavaScript calls the scripts, so it can't call a Swift accessor of the same property",
          line: 15,
          column: 5
        ),
        DiagnosticSpec(
          message: "Declare a @JS property written in JavaScript on its own, with one name in the declaration",
          line: 19,
          column: 20
        ),
      ]
    )
  }

  @Test
  func
    `Class macros report #script in a subscript, a deinitializer and a default value of a function written in JavaScript`()
  {
    assertExpansion(
      """
      @SharedObject
      public final class Grid: SharedObject {
        @JS
        subscript(index: Int) -> Int {
          #script("return 0;")
        }

        deinit {
          #script("return;")
        }

        @JS
        func pad(text: String = #script("return '';")) -> String {
          #script("return text;")
        }
      }
      """,
      expandedSource: #"""
        public final class Grid: SharedObject {
          @JS
          subscript(index: Int) -> Int {
            fatalError("This member is implemented in JavaScript")
          }

          deinit {
            fatalError("This member is implemented in JavaScript")
          }

          @JS
          @available(*, unavailable, message: "'pad(text:)' is implemented in JavaScript")
          func pad(text: String = fatalError("'pad(text:)' is implemented in JavaScript")) -> String {
            fatalError("'pad(text:)' is implemented in JavaScript")
          }

          nonisolated public override class var _jsName: String {
            "Grid"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Grid.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            try prototype.setProperty("pad", value: runtime.eval(label: "Grid.prototype.pad", "({ \"pad\": function (text) { return text;\n} })[\"pad\"]"))
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """#,
      diagnostics: [
        DiagnosticSpec(message: unsupportedDeclarationMessage, line: 5, column: 5),
        DiagnosticSpec(message: unsupportedDeclarationMessage, line: 9, column: 5),
        DiagnosticSpec(message: placementMessage, line: 13, column: 27),
      ],
      // Without `@JS`, which reports the subscript and the default value itself.
      macroSpecs: scriptMacroSpecs.filter { $0.key != "JS" }
    )
  }

  @Test
  func `Class macros leave out a property that misuses #script, with its conformance assertion`() {
    assertExpansion(
      """
      @ExpoModule
      public final class Settings: Module {
        @JS
        var options: Options {
          print("options")
          #script("return {};")
        }

        @JS
        var defaults: Options {
          Options()
        }
      }
      """,
      expandedSource: """
        public final class Settings: Module {
          @JavaScriptActor
          var options: Options {
            print("options")
            fatalError("'options' is implemented in JavaScript")
          }
          @JavaScriptActor
          var defaults: Options {
            Options()
          }

          nonisolated public static let _jsName = "Settings"

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let defaultsDescriptor = runtime.createObject()
            defaultsDescriptor.setProperty("enumerable", value: true)
            defaultsDescriptor.setProperty("get") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              try Options.encode(self.defaults, into: result, in: runtime)
            }
            object.defineProperty("defaults", descriptor: defaultsDescriptor)
          }

          private func _assertTypesConformance() {
            func defaults(_: (some JavaScriptEncodable & ~Copyable).Type) {
            }
            defaults(Options.self)
          }
        }
        """,
      diagnostics: [DiagnosticSpec(message: placementMessage, line: 6, column: 5)]
    )
  }

  @Test
  func `@JS reports the options and the runtime parameter that don't apply to a member written in JavaScript`() {
    assertExpansion(
      """
      @JS(.concurrent)
      func load() async -> String {
        #script("return '';")
      }

      @JS(.withAsync("fetchAsync"))
      func fetch(in runtime: borrowing JavaScriptRuntime) -> String {
        #script("return '';")
      }

      @JS(.cached)
      var version: String {
        #script("return '1.0';")
      }
      """,
      expandedSource: """
        func load() async -> String {
          #script("return '';")
        }
        func fetch(in runtime: borrowing JavaScriptRuntime) -> String {
          #script("return '';")
        }
        var version: String {
          #script("return '1.0';")
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "'.concurrent' doesn't apply to a @JS member written in JavaScript: the script runs on the JavaScript thread. Remove '.concurrent'",
          line: 1,
          column: 1
        ),
        DiagnosticSpec(
          message:
            "'.withAsync' doesn't apply to a @JS function written in JavaScript: the script can return a promise itself, and the script of an 'async' function is the body of an 'async function'. Remove '.withAsync'",
          line: 6,
          column: 5
        ),
        DiagnosticSpec(
          message:
            "A @JS function written in JavaScript can't take the JavaScript runtime: JavaScript calls the script directly, so no binding passes the runtime. Remove the parameter",
          line: 7,
          column: 12
        ),
        DiagnosticSpec(
          message:
            "'.cached' applies only to a getter written in Swift, not to one written in JavaScript. Remove '.cached'",
          line: 11,
          column: 1
        ),
      ],
      macroSpecs: jsOnlySpecs
    )
  }

  @Test
  func `@JS reports a default value and a name that isn't a JavaScript identifier on a member written in JavaScript`() {
    assertExpansion(
      """
      @JS
      func pad(text: String, by count: Int = 2) -> String {
        #script("return text;")
      }

      @JS
      func label(`my value`: Int, 🐶: Int) -> String {
        #script("return '';")
      }

      @JS
      var tag: String {
        get { #script("return '';") }
        set(`new tag`) { #script("this._tag = 1;") }
      }
      """,
      expandedSource: """
        func pad(text: String, by count: Int = 2) -> String {
          #script("return text;")
        }
        func label(`my value`: Int, 🐶: Int) -> String {
          #script("return '';")
        }
        var tag: String {
          get { #script("return '';") }
          set(`new tag`) { #script("this._tag = 1;") }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A parameter of a @JS function written in JavaScript can't have a default value: JavaScript calls the script directly, so Swift never applies the default. Make the type optional, such as 'String?', and apply the default in the script",
          line: 2,
          column: 38
        ),
        DiagnosticSpec(
          message:
            "'my value' can't name a parameter of a @JS member written in JavaScript, since it isn't a JavaScript identifier. Rename the parameter",
          line: 7,
          column: 12
        ),
        DiagnosticSpec(
          message:
            "'🐶' can't name a parameter of a @JS member written in JavaScript, since it isn't a JavaScript identifier. Rename the parameter",
          line: 7,
          column: 29
        ),
        DiagnosticSpec(
          message:
            "'new tag' can't name a parameter of a @JS member written in JavaScript, since it isn't a JavaScript identifier. Rename the parameter",
          line: 14,
          column: 7
        ),
      ],
      macroSpecs: jsOnlySpecs
    )
  }

  @Test
  func `@JS reports a parameter of a member written in JavaScript without a name or with a reserved name`() {
    assertExpansion(
      """
      @JS
      func shift(_: Int, delete: Int) -> Int {
        #script("return 0;")
      }

      @JS
      var level: Int {
        get { #script("return 0;") }
        set(new) { #script("this._level = new;") }
      }
      """,
      expandedSource: """
        func shift(_: Int, delete: Int) -> Int {
          #script("return 0;")
        }
        var level: Int {
          get { #script("return 0;") }
          set(new) { #script("this._level = new;") }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A parameter of a @JS function written in JavaScript needs a name: the script reads the argument by the name of its parameter. Name the parameter, such as '_ value: Int'",
          line: 2,
          column: 12
        ),
        DiagnosticSpec(
          message:
            "'delete' can't name a parameter of a @JS member written in JavaScript, since JavaScript reserves the word. Rename the parameter",
          line: 2,
          column: 20
        ),
        DiagnosticSpec(
          message:
            "'new' can't name a parameter of a @JS member written in JavaScript, since JavaScript reserves the word. Rename the parameter",
          line: 9,
          column: 7
        ),
      ],
      macroSpecs: jsOnlySpecs
    )
  }
}
