import ExpoModulesMacrosCore
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private func assertExpansion(
  _ original: String,
  expandedSource expected: String,
  conformances: [TypeSyntax] = ["Record"],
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
    macroSpecs: ["Record": MacroSpec(type: RecordMacro.self, conformances: conformances)],
    fixedSource: fixedSource,
    indentationWidth: .spaces(2),
    failureHandler: recordIssue,
    fileID: fileID,
    filePath: filePath,
    line: line,
    column: column
  )
}

@Suite("@Record macro")
struct RecordMacroTests {
  @Test
  func `All stored properties become record properties with requiredness inferred from the declaration`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var name: String
        var count: Int = 0
        var note: String?
      }
      """,
      expandedSource: """
        struct Options {
          var name: String
          var count: Int = 0
          var note: String?

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(name: String, count: Int, note: String? = nil) {
            self.name = name
            self.count = count
            self.note = note
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            dictionary["count"] = self.count
            dictionary["note"] = self.note
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
              self._name1 = JavaScriptPropNameID(runtime, string: "count")
              self._name2 = JavaScriptPropNameID(runtime, string: "note")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { countJSValue in
              return countJSValue.isUndefined() ? 0 : try Int.decode(countJSValue, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { noteJSValue in
              return try String?.decode(noteJSValue, in: runtime)
            }
            return Self(name: field0, count: field1, note: field2)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            try object.setProperty(_propNames._name1, encoding: value.count)
            try object.setProperty(_propNames._name2, encoding: value.note)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            try object.setProperty(_propNames._name1, encoding: value.count)
            try object.setProperty(_propNames._name2, encoding: value.note)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Implicitly-unwrapped optional property normalizes to optional in the decode and encode calls`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var owner: MyRecord!
      }
      """,
      expandedSource: """
        struct Options {
          var owner: MyRecord!

          private func _assertTypesConformance() {
            func owner(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            owner(MyRecord.self)
          }

          nonisolated public init() {
          }

          nonisolated public init(owner: MyRecord! = nil) {
            self.owner = owner
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["owner"] = self.owner
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "owner")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { ownerJSValue in
              return try MyRecord?.decode(ownerJSValue, in: runtime)
            }
            return Self(owner: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.owner)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.owner)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `A parenthesized optional property is optional, not required`() {
    // Swift treats `(Int?)` as `Int?`: it defaults to `nil` and JS may leave it out.
    assertExpansion(
      """
      @Record
      struct Options {
        var count: (Int?)
      }
      """,
      expandedSource: """
        struct Options {
          var count: (Int?)

          nonisolated public init() {
          }

          nonisolated public init(count: (Int?) = nil) {
            self.count = count
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["count"] = self.count
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "count")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { countJSValue in
              return try (Int?).decode(countJSValue, in: runtime)
            }
            return Self(count: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.count)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.count)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Non-primitive properties are checked in a single conformance-assertion peer`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var primary: MyRecord
        var tags: [Tag]
        var count: Int = 0
      }
      """,
      expandedSource: """
        struct Options {
          var primary: MyRecord
          var tags: [Tag]
          var count: Int = 0

          private func _assertTypesConformance() {
            func primary(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            primary(MyRecord.self)
            func tags(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            tags([Tag].self)
          }

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(primary: MyRecord, tags: [Tag], count: Int) {
            self.primary = primary
            self.tags = tags
            self.count = count
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["primary"] = self.primary
            dictionary["tags"] = self.tags
            dictionary["count"] = self.count
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "primary")
              self._name1 = JavaScriptPropNameID(runtime, string: "tags")
              self._name2 = JavaScriptPropNameID(runtime, string: "count")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { primaryJSValue in
              guard !primaryJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("primary")
              }
              return try MyRecord.decode(primaryJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { tagsJSValue in
              guard !tagsJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("tags")
              }
              return try [Tag].decode(tagsJSValue, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { countJSValue in
              return countJSValue.isUndefined() ? 0 : try Int.decode(countJSValue, in: runtime)
            }
            return Self(primary: field0, tags: field1, count: field2)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.primary)
            try object.setProperty(_propNames._name1, encoding: value.tags)
            try object.setProperty(_propNames._name2, encoding: value.count)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.primary)
            try object.setProperty(_propNames._name1, encoding: value.tags)
            try object.setProperty(_propNames._name2, encoding: value.count)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Containers of primitives skip the conformance assertion`() {
    assertExpansion(
      """
      @Record
      struct Layout {
        var grid: [[Int]]
        var labels: [String: String]
        var tags: Set<String>
      }
      """,
      expandedSource: """
        struct Layout {
          var grid: [[Int]]
          var labels: [String: String]
          var tags: Set<String>

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(grid: [[Int]], labels: [String: String], tags: Set<String>) {
            self.grid = grid
            self.labels = labels
            self.tags = tags
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["grid"] = self.grid
            dictionary["labels"] = self.labels
            dictionary["tags"] = self.tags
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "grid")
              self._name1 = JavaScriptPropNameID(runtime, string: "labels")
              self._name2 = JavaScriptPropNameID(runtime, string: "tags")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { gridJSValue in
              guard !gridJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("grid")
              }
              return try [[Int]].decode(gridJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { labelsJSValue in
              guard !labelsJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("labels")
              }
              return try [String: String].decode(labelsJSValue, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { tagsJSValue in
              guard !tagsJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("tags")
              }
              return try Set<String>.decode(tagsJSValue, in: runtime)
            }
            return Self(grid: field0, labels: field1, tags: field2)
          }

          @JavaScriptActor
          public static func encode(_ value: Layout, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.grid)
            try object.setProperty(_propNames._name1, encoding: value.labels)
            try object.setProperty(_propNames._name2, encoding: value.tags)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Layout,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.grid)
            try object.setProperty(_propNames._name1, encoding: value.labels)
            try object.setProperty(_propNames._name2, encoding: value.tags)
            slot.emplace(object)
          }
        }

        extension Layout: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Property types are inferred from scalar literal defaults when the annotation is omitted`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var name = "foo"
        var ratio = 1.0
        var count = 0
        var flag = false
      }
      """,
      expandedSource: """
        struct Options {
          var name = "foo"
          var ratio = 1.0
          var count = 0
          var flag = false

          nonisolated public init() {
          }

          nonisolated public init(name: String, ratio: Double, count: Int, flag: Bool) {
            self.name = name
            self.ratio = ratio
            self.count = count
            self.flag = flag
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            dictionary["ratio"] = self.ratio
            dictionary["count"] = self.count
            dictionary["flag"] = self.flag
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID
            let _name3: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
              self._name1 = JavaScriptPropNameID(runtime, string: "ratio")
              self._name2 = JavaScriptPropNameID(runtime, string: "count")
              self._name3 = JavaScriptPropNameID(runtime, string: "flag")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              return nameJSValue.isUndefined() ? "foo" : try String.decode(nameJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { ratioJSValue in
              return ratioJSValue.isUndefined() ? 1.0 : try Double.decode(ratioJSValue, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { countJSValue in
              return countJSValue.isUndefined() ? 0 : try Int.decode(countJSValue, in: runtime)
            }
            let field3 = try object.withBorrowedProperty(_propNames._name3) { flagJSValue in
              return flagJSValue.isUndefined() ? false : try Bool.decode(flagJSValue, in: runtime)
            }
            return Self(name: field0, ratio: field1, count: field2, flag: field3)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            try object.setProperty(_propNames._name1, encoding: value.ratio)
            try object.setProperty(_propNames._name2, encoding: value.count)
            try object.setProperty(_propNames._name3, encoding: value.flag)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            try object.setProperty(_propNames._name1, encoding: value.ratio)
            try object.setProperty(_propNames._name2, encoding: value.count)
            try object.setProperty(_propNames._name3, encoding: value.flag)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `A non-literal default without an annotation still requires an explicit type`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var items = []
      }
      """,
      expandedSource: """
        struct Options {
          var items = []
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Record properties must declare an explicit type: 'items' has none",
          line: 1,
          column: 1
        )
      ]
    )
  }

  @Test
  func `static, private and fileprivate properties and computed properties are excluded`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var name: String
        static let shared = "x"
        private var secret: Int = 0
        fileprivate var hidden: Bool = false
        var computed: Int { 1 }
      }
      """,
      expandedSource: """
        struct Options {
          var name: String
          static let shared = "x"
          private var secret: Int = 0
          fileprivate var hidden: Bool = false
          var computed: Int { 1 }

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(name: String) {
            self.name = name
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            return Self(name: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Empty record synthesizes the full surface with no properties`() {
    assertExpansion(
      """
      @Record
      struct Empty {
      }
      """,
      expandedSource: """
        struct Empty {

          nonisolated public init() {

          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            _ = try value.asObject(in: runtime)
            return Self()
          }

          @JavaScriptActor
          public static func encode(_ value: Empty, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Empty,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            slot.emplace(object)
          }
        }

        extension Empty: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Struct with only defaulted properties gets an explicit init() for Record conformance`() {
    assertExpansion(
      """
      @Record
      struct Point {
        var x: Double = 0
        var y: Double = 0
      }
      """,
      expandedSource: """
        struct Point {
          var x: Double = 0
          var y: Double = 0

          nonisolated public init() {
          }

          nonisolated public init(x: Double, y: Double) {
            self.x = x
            self.y = y
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["x"] = self.x
            dictionary["y"] = self.y
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "x")
              self._name1 = JavaScriptPropNameID(runtime, string: "y")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { xJSValue in
              return xJSValue.isUndefined() ? 0 : try Double.decode(xJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { yJSValue in
              return yJSValue.isUndefined() ? 0 : try Double.decode(yJSValue, in: runtime)
            }
            return Self(x: field0, y: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: Point, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.x)
            try object.setProperty(_propNames._name1, encoding: value.y)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Point,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.x)
            try object.setProperty(_propNames._name1, encoding: value.y)
            slot.emplace(object)
          }
        }

        extension Point: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `A class with a superclass produces a diagnostic`() {
    assertExpansion(
      """
      @Record
      final class Child: Parent {
        var extra: String = ""
      }
      """,
      expandedSource: """
        final class Child: Parent {
          var extra: String = ""
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Record class 'Child' can't have an inheritance clause: a record class can't have a superclass, and the macro can't tell a superclass from a protocol. Declare protocol conformances in an extension",
          line: 2,
          column: 18
        )
      ]
    )
  }

  @Test
  func `A class whose inheritance clause lists only protocols produces a diagnostic`() {
    assertExpansion(
      """
      @Record
      final class Options: CustomStringConvertible {
        var name: String = ""
        var description: String { name }
      }
      """,
      expandedSource: """
        final class Options: CustomStringConvertible {
          var name: String = ""
          var description: String { name }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Record class 'Options' can't have an inheritance clause: a record class can't have a superclass, and the macro can't tell a superclass from a protocol. Declare protocol conformances in an extension",
          line: 2,
          column: 20
        )
      ]
    )
  }

  @Test
  func `A class that isn't final produces a diagnostic with a fix-it`() {
    assertExpansion(
      """
      @Record
      class Options {
        var count: Int = 0
      }
      """,
      expandedSource: """
        class Options {
          var count: Int = 0
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Record class 'Options' must be final, because the macro doesn't support subclasses of a record",
          line: 2,
          column: 1,
          fixIts: [FixItSpec(message: "Mark the class 'final'")]
        )
      ],
      fixedSource: """
        @Record
        final class Options {
          var count: Int = 0
        }
        """
    )
  }

  @Test
  func `The final fix-it goes after the other modifiers`() {
    assertExpansion(
      """
      @Record
      public class Options {
        public var count: Int = 0
      }
      """,
      expandedSource: """
        public class Options {
          public var count: Int = 0
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Record class 'Options' must be final, because the macro doesn't support subclasses of a record",
          line: 2,
          column: 8,
          fixIts: [FixItSpec(message: "Mark the class 'final'")]
        )
      ],
      fixedSource: """
        @Record
        public final class Options {
          public var count: Int = 0
        }
        """
    )
  }

  @Test
  func `An open class produces a diagnostic without a fix-it`() {
    assertExpansion(
      """
      @Record
      open class Options {
        public var count: Int = 0
      }
      """,
      expandedSource: """
        open class Options {
          public var count: Int = 0
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Record class 'Options' must be final, because the macro doesn't support subclasses of a record",
          line: 2,
          column: 6
        )
      ]
    )
  }

  @Test
  func `Final class gets init() and the Record conformance`() {
    assertExpansion(
      """
      @Record
      final class Options {
        var name: String
      }
      """,
      expandedSource: """
        final class Options {
          var name: String

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(name: String) {
            self.name = name
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            return Self(name: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Type already declaring Record does not get a redundant extension`() {
    assertExpansion(
      """
      @Record
      struct Options: Record {
        var name: String
      }
      """,
      expandedSource: """
        struct Options: Record {
          var name: String

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(name: String) {
            self.name = name
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            return Self(name: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            slot.emplace(object)
          }
        }
        """
    )
  }

  @Test
  func `Type already declaring a nonisolated Record does not get a redundant extension`() {
    // A module with a default isolation needs `nonisolated` on a conformance that the author declares.
    assertExpansion(
      """
      @Record
      struct Options: nonisolated Record {
        var name: String
      }
      """,
      expandedSource: """
        struct Options: nonisolated Record {
          var name: String

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(name: String) {
            self.name = name
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            return Self(name: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            slot.emplace(object)
          }
        }
        """
    )
  }

  @Test
  func `A leftover @Field attribute produces a diagnostic`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var name: String
        @Field var defaultName = "foo"
      }
      """,
      expandedSource: """
        struct Options {
          var name: String
          @Field var defaultName = "foo"
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Field is no longer used: @Record treats every stored property as a record property. Remove the @Field attribute",
          line: 4,
          column: 3,
          fixIts: [FixItSpec(message: "Remove the '@Field' attribute")]
        )
      ],
      fixedSource: """
        @Record
        struct Options {
          var name: String
          var defaultName = "foo"
        }
        """
    )
  }

  @Test
  func `Every leftover @Field attribute is reported, and one with arguments gets no fix-it`() {
    assertExpansion(
      """
      @Record
      struct Options {
        @Field("full_name") var name: String = ""
        @Field
        var age: Int = 0
      }
      """,
      expandedSource: """
        struct Options {
          @Field("full_name") var name: String = ""
          @Field
          var age: Int = 0
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Field is no longer used: @Record treats every stored property as a record property, named after the property. Remove the @Field attribute, and rename the property if its arguments set another key",
          line: 3,
          column: 3
        ),
        DiagnosticSpec(
          message:
            "@Field is no longer used: @Record treats every stored property as a record property. Remove the @Field attribute",
          line: 4,
          column: 3,
          fixIts: [FixItSpec(message: "Remove the '@Field' attribute")]
        ),
      ],
      fixedSource: """
        @Record
        struct Options {
          @Field("full_name") var name: String = ""
          var age: Int = 0
        }
        """
    )
  }

  @Test
  func `Applying @Record to an enum produces a diagnostic`() {
    assertExpansion(
      """
      @Record
      enum NotARecord {
      }
      """,
      expandedSource: """
        enum NotARecord {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Record can only be applied to a struct or class",
          line: 1,
          column: 1
        )
      ]
    )
  }

  @Test
  func `Author-declared init() is not duplicated`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var x: Double = 0
        var y: Double = 0

        init() {
          x = 1
          y = 2
        }
      }
      """,
      expandedSource: """
        struct Options {
          var x: Double = 0
          var y: Double = 0

          init() {
            x = 1
            y = 2
          }

          nonisolated public init(x: Double, y: Double) {
            self.x = x
            self.y = y
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["x"] = self.x
            dictionary["y"] = self.y
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "x")
              self._name1 = JavaScriptPropNameID(runtime, string: "y")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { xJSValue in
              return xJSValue.isUndefined() ? 0 : try Double.decode(xJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { yJSValue in
              return yJSValue.isUndefined() ? 0 : try Double.decode(yJSValue, in: runtime)
            }
            return Self(x: field0, y: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.x)
            try object.setProperty(_propNames._name1, encoding: value.y)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.x)
            try object.setProperty(_propNames._name1, encoding: value.y)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Author-declared memberwise init is not duplicated`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var x: Double = 0
        var y: Double = 0

        init(x: Double, y: Double) {
          self.x = x
          self.y = y
        }
      }
      """,
      expandedSource: """
        struct Options {
          var x: Double = 0
          var y: Double = 0

          init(x: Double, y: Double) {
            self.x = x
            self.y = y
          }

          nonisolated public init() {
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["x"] = self.x
            dictionary["y"] = self.y
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "x")
              self._name1 = JavaScriptPropNameID(runtime, string: "y")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { xJSValue in
              return xJSValue.isUndefined() ? 0 : try Double.decode(xJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { yJSValue in
              return yJSValue.isUndefined() ? 0 : try Double.decode(yJSValue, in: runtime)
            }
            return Self(x: field0, y: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.x)
            try object.setProperty(_propNames._name1, encoding: value.y)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.x)
            try object.setProperty(_propNames._name1, encoding: value.y)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Author-declared memberwise init matches an escaped property name by its bare label`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var `default`: Int = 0

        init(default: Int) {
          self.default = `default`
        }
      }
      """,
      expandedSource: """
        struct Options {
          var `default`: Int = 0

          init(default: Int) {
            self.default = `default`
          }

          nonisolated public init() {
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["default"] = self.`default`
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "default")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { `defaultJSValue` in
              return `defaultJSValue`.isUndefined() ? 0 : try Int.decode(`defaultJSValue`, in: runtime)
            }
            return Self(default: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.`default`)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.`default`)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func
    `Optional free-form dictionary property converts through the dedicated free-form methods on the JS-object paths`()
  {
    assertExpansion(
      """
      @Record
      struct Report {
        var name: String
        var attributes: [String: Any]?
      }
      """,
      expandedSource: """
        struct Report {
          var name: String
          var attributes: [String: Any]?

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(name: String, attributes: [String: Any]? = nil) {
            self.name = name
            self.attributes = attributes
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            dictionary["attributes"] = self.attributes
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
              self._name1 = JavaScriptPropNameID(runtime, string: "attributes")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { attributesJSValue in
              return try attributesJSValue.isUndefined() || attributesJSValue.isNull() ? nil : JavaScriptValue.decodeAnyDictionary(attributesJSValue, in: runtime)
            }
            return Self(name: field0, attributes: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: Report, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            object.setProperty(_propNames._name1, value: value.attributes == nil ? .null() : try JavaScriptValue.encodeAnyDictionary(value.attributes!, in: runtime))
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Report,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            object.setProperty(_propNames._name1, value: value.attributes == nil ? .null() : try JavaScriptValue.encodeAnyDictionary(value.attributes!, in: runtime))
            slot.emplace(object)
          }
        }

        extension Report: nonisolated Record {
        }
        """
    )
  }

  @Test
  func
    `Array, defaulted dictionary and nested free-form properties pick the dedicated or the generic free-form methods`()
  {
    assertExpansion(
      """
      @Record
      struct Payload {
        var items: [Any]
        var meta: [String : Any] = [:]
        var groups: [String: [Any]]?
      }
      """,
      expandedSource: """
        struct Payload {
          var items: [Any]
          var meta: [String : Any] = [:]
          var groups: [String: [Any]]?

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(items: [Any], meta: [String : Any], groups: [String: [Any]]? = nil) {
            self.items = items
            self.meta = meta
            self.groups = groups
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["items"] = self.items
            dictionary["meta"] = self.meta
            dictionary["groups"] = self.groups
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "items")
              self._name1 = JavaScriptPropNameID(runtime, string: "meta")
              self._name2 = JavaScriptPropNameID(runtime, string: "groups")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { itemsJSValue in
              guard !itemsJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("items")
              }
              return try JavaScriptValue.decodeAnyArray(itemsJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { metaJSValue in
              return metaJSValue.isUndefined() ? [:] : try JavaScriptValue.decodeAnyDictionary(metaJSValue, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { groupsJSValue in
              return try JavaScriptValue.decodeAny(groupsJSValue.copied(in: runtime), as: [String: [Any]]?.self, in: runtime)
            }
            return Self(items: field0, meta: field1, groups: field2)
          }

          @JavaScriptActor
          public static func encode(_ value: Payload, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            object.setProperty(_propNames._name0, value: try JavaScriptValue.encodeAnyArray(value.items, in: runtime))
            object.setProperty(_propNames._name1, value: try JavaScriptValue.encodeAnyDictionary(value.meta, in: runtime))
            object.setProperty(_propNames._name2, value: try JavaScriptValue.encodeAny(value.groups as Any, in: runtime))
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Payload,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            object.setProperty(_propNames._name0, value: try JavaScriptValue.encodeAnyArray(value.items, in: runtime))
            object.setProperty(_propNames._name1, value: try JavaScriptValue.encodeAnyDictionary(value.meta, in: runtime))
            object.setProperty(_propNames._name2, value: try JavaScriptValue.encodeAny(value.groups as Any, in: runtime))
            slot.emplace(object)
          }
        }

        extension Payload: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Bare Any properties skip the conformance assertion`() {
    assertExpansion(
      """
      @Record
      struct Payload {
        var value: Any
        var maybe: Any?
      }
      """,
      expandedSource: """
        struct Payload {
          var value: Any
          var maybe: Any?

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(value: Any, maybe: Any? = nil) {
            self.value = value
            self.maybe = maybe
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["value"] = self.value
            dictionary["maybe"] = self.maybe
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "value")
              self._name1 = JavaScriptPropNameID(runtime, string: "maybe")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { valueJSValue in
              guard !valueJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("value")
              }
              return try JavaScriptValue.decodeAny(valueJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { maybeJSValue in
              return try maybeJSValue.isUndefined() || maybeJSValue.isNull() ? nil : JavaScriptValue.decodeAny(maybeJSValue, in: runtime)
            }
            return Self(value: field0, maybe: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: Payload, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            object.setProperty(_propNames._name0, value: try JavaScriptValue.encodeAny(value.value, in: runtime))
            object.setProperty(_propNames._name1, value: value.maybe == nil ? .null() : try JavaScriptValue.encodeAny(value.maybe!, in: runtime))
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Payload,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            object.setProperty(_propNames._name0, value: try JavaScriptValue.encodeAny(value.value, in: runtime))
            object.setProperty(_propNames._name1, value: value.maybe == nil ? .null() : try JavaScriptValue.encodeAny(value.maybe!, in: runtime))
            slot.emplace(object)
          }
        }

        extension Payload: nonisolated Record {
        }
        """
    )
  }

  @Test(arguments: ["[Int: Any]", "Box<Any>", "[String: (Any, Int)]", "Set<[String: Any]>"])
  func `Free-form type that can't convert produces a diagnostic`(type: String) {
    assertExpansion(
      """
      @Record
      struct Payload {
        var value: \(type)
      }
      """,
      expandedSource: """
        struct Payload {
          var value: \(type)
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Record property 'value' can't be typed '\(type)', because a type holding Any converts to and from JavaScript only when it's built from Any, arrays, String-keyed dictionaries and optionals. Use one of those shapes, such as [String: Any], or JavaScriptValue to keep the JavaScript value unconverted",
          line: 1,
          column: 1
        )
      ]
    )
  }

  @Test
  func `Swift.Any is recognized as Any`() {
    assertExpansion(
      """
      @Record
      struct Payload {
        var value: Swift.Any
        var list: [Swift.Any]?
      }
      """,
      expandedSource: """
        struct Payload {
          var value: Swift.Any
          var list: [Swift.Any]?

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(value: Swift.Any, list: [Swift.Any]? = nil) {
            self.value = value
            self.list = list
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["value"] = self.value
            dictionary["list"] = self.list
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "value")
              self._name1 = JavaScriptPropNameID(runtime, string: "list")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { valueJSValue in
              guard !valueJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("value")
              }
              return try JavaScriptValue.decodeAny(valueJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { listJSValue in
              return try listJSValue.isUndefined() || listJSValue.isNull() ? nil : JavaScriptValue.decodeAnyArray(listJSValue, in: runtime)
            }
            return Self(value: field0, list: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: Payload, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            object.setProperty(_propNames._name0, value: try JavaScriptValue.encodeAny(value.value, in: runtime))
            object.setProperty(_propNames._name1, value: value.list == nil ? .null() : try JavaScriptValue.encodeAnyArray(value.list!, in: runtime))
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Payload,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            object.setProperty(_propNames._name0, value: try JavaScriptValue.encodeAny(value.value, in: runtime))
            object.setProperty(_propNames._name1, value: value.list == nil ? .null() : try JavaScriptValue.encodeAnyArray(value.list!, in: runtime))
            slot.emplace(object)
          }
        }

        extension Payload: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Escaped property names read and write the bare key`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var `default`: Int = 0
        var `class`: String
      }
      """,
      expandedSource: """
        struct Options {
          var `default`: Int = 0
          var `class`: String

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(`default`: Int, `class`: String) {
            self.`default` = `default`
            self.`class` = `class`
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["default"] = self.`default`
            dictionary["class"] = self.`class`
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "default")
              self._name1 = JavaScriptPropNameID(runtime, string: "class")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { `defaultJSValue` in
              return `defaultJSValue`.isUndefined() ? 0 : try Int.decode(`defaultJSValue`, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { `classJSValue` in
              guard !`classJSValue`.isUndefined() else {
                throw RecordPropertyRequiredException("class")
              }
              return try String.decode(`classJSValue`, in: runtime)
            }
            return Self(default: field0, class: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.`default`)
            try object.setProperty(_propNames._name1, encoding: value.`class`)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.`default`)
            try object.setProperty(_propNames._name1, encoding: value.`class`)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `A property named object doesn't collide with the local holding the JS object`() {
    assertExpansion(
      """
      @Record
      struct Payload {
        var object: String
        var count: Int = 0
      }
      """,
      expandedSource: """
        struct Payload {
          var object: String
          var count: Int = 0

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(object: String, count: Int) {
            self.object = object
            self.count = count
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["object"] = self.object
            dictionary["count"] = self.count
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "object")
              self._name1 = JavaScriptPropNameID(runtime, string: "count")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { objectJSValue in
              guard !objectJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("object")
              }
              return try String.decode(objectJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { countJSValue in
              return countJSValue.isUndefined() ? 0 : try Int.decode(countJSValue, in: runtime)
            }
            return Self(object: field0, count: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: Payload, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.object)
            try object.setProperty(_propNames._name1, encoding: value.count)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Payload,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.object)
            try object.setProperty(_propNames._name1, encoding: value.count)
            slot.emplace(object)
          }
        }

        extension Payload: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Properties named like the factories' parameters and temporaries don't collide with them`() {
    assertExpansion(
      """
      @Record
      struct Conflicts {
        var dictionary: String
        var appContext: String
        var runtime: String
        var name: String
        var nameValue: Int = 0
      }
      """,
      expandedSource: """
        struct Conflicts {
          var dictionary: String
          var appContext: String
          var runtime: String
          var name: String
          var nameValue: Int = 0

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(dictionary: String, appContext: String, runtime: String, name: String, nameValue: Int) {
            self.dictionary = dictionary
            self.appContext = appContext
            self.runtime = runtime
            self.name = name
            self.nameValue = nameValue
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["dictionary"] = self.dictionary
            dictionary["appContext"] = self.appContext
            dictionary["runtime"] = self.runtime
            dictionary["name"] = self.name
            dictionary["nameValue"] = self.nameValue
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID
            let _name3: JavaScriptPropNameID
            let _name4: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "dictionary")
              self._name1 = JavaScriptPropNameID(runtime, string: "appContext")
              self._name2 = JavaScriptPropNameID(runtime, string: "runtime")
              self._name3 = JavaScriptPropNameID(runtime, string: "name")
              self._name4 = JavaScriptPropNameID(runtime, string: "nameValue")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { dictionaryJSValue in
              guard !dictionaryJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("dictionary")
              }
              return try String.decode(dictionaryJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { appContextJSValue in
              guard !appContextJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("appContext")
              }
              return try String.decode(appContextJSValue, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { runtimeJSValue in
              guard !runtimeJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("runtime")
              }
              return try String.decode(runtimeJSValue, in: runtime)
            }
            let field3 = try object.withBorrowedProperty(_propNames._name3) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            let field4 = try object.withBorrowedProperty(_propNames._name4) { nameValueJSValue in
              return nameValueJSValue.isUndefined() ? 0 : try Int.decode(nameValueJSValue, in: runtime)
            }
            return Self(dictionary: field0, appContext: field1, runtime: field2, name: field3, nameValue: field4)
          }

          @JavaScriptActor
          public static func encode(_ value: Conflicts, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.dictionary)
            try object.setProperty(_propNames._name1, encoding: value.appContext)
            try object.setProperty(_propNames._name2, encoding: value.runtime)
            try object.setProperty(_propNames._name3, encoding: value.name)
            try object.setProperty(_propNames._name4, encoding: value.nameValue)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Conflicts,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.dictionary)
            try object.setProperty(_propNames._name1, encoding: value.appContext)
            try object.setProperty(_propNames._name2, encoding: value.runtime)
            try object.setProperty(_propNames._name3, encoding: value.name)
            try object.setProperty(_propNames._name4, encoding: value.nameValue)
            slot.emplace(object)
          }
        }

        extension Conflicts: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `A generic record names its properties with strings and caches no property names`() {
    assertExpansion(
      """
      @Record
      struct Box<T: AnyArgument & JavaScriptDecodable & JavaScriptEncodable> {
        var value: T
      }
      """,
      expandedSource: """
        struct Box<T: AnyArgument & JavaScriptDecodable & JavaScriptEncodable> {
          var value: T

          private func _assertTypesConformance() {
            func value(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            value(T.self)
          }

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(value: T) {
            self.value = value
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["value"] = self.value
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let field0 = try object.withBorrowedProperty("value") { valueJSValue in
              guard !valueJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("value")
              }
              return try T.decode(valueJSValue, in: runtime)
            }
            return Self(value: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Box, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            try object.setProperty("value", encoding: value.value)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Box,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            try object.setProperty("value", encoding: value.value)
            slot.emplace(object)
          }
        }

        extension Box: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `A record nested in a generic type names its properties with strings and caches no property names`() {
    assertExpansion(
      """
      struct Outer<Element> {
        @Record
        struct Options {
          var name: String
        }
      }
      """,
      expandedSource: """
        struct Outer<Element> {
          struct Options {
            var name: String

            nonisolated public init() {
              fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
            }

            nonisolated public init(name: String) {
              self.name = name
            }

            @JavaScriptActor
            public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
              let runtime = try appContext.runtime
              return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
                return try decode(borrowedValue, in: runtime)
              }
            }

            nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
              throw RecordDictionaryConversionException(String(describing: Self.self))
            }

            nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
              var dictionary: [String: Any] = [:]
              dictionary["name"] = self.name
              return dictionary
            }

            @JavaScriptActor
            public func toObject(appContext: AppContext) throws -> JavaScriptObject {
              return try Self.encode(self, in: appContext.runtime).asObject()
            }

            @JavaScriptActor
            public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
              let object = try value.asObject(in: runtime)
              let field0 = try object.withBorrowedProperty("name") { nameJSValue in
                guard !nameJSValue.isUndefined() else {
                  throw RecordPropertyRequiredException("name")
                }
                return try String.decode(nameJSValue, in: runtime)
              }
              return Self(name: field0)
            }

            @JavaScriptActor
            public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
              let object = runtime.createObject()
              try object.setProperty("name", encoding: value.name)
              return object.takeValue()
            }

            @JavaScriptActor
            public static func encode(
              _ value: Options,
              into slot: borrowing JavaScriptValue.Slot,
              in runtime: borrowing JavaScriptRuntime
            ) throws {
              let object = runtime.createObject()
              try object.setProperty("name", encoding: value.name)
              slot.emplace(object)
            }
          }
        }

        extension Outer.Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `A closure property produces a diagnostic on the closure type`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var name: String
        var onTap: (Int) -> Void
      }
      """,
      expandedSource: """
        struct Options {
          var name: String
          var onTap: (Int) -> Void
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Record property 'onTap' can't hold a closure: a record property is also encoded to JavaScript, and a native closure can't be encoded",
          line: 4,
          column: 14
        )
      ]
    )
  }

  @Test
  func `A closure nested in a property type produces a diagnostic on the closure type`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var handlers: [String: ((Any) -> Void)?] = [:]
      }
      """,
      expandedSource: """
        struct Options {
          var handlers: [String: ((Any) -> Void)?] = [:]
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Record property 'handlers' can't hold a closure: a record property is also encoded to JavaScript, and a native closure can't be encoded",
          line: 3,
          column: 27
        )
      ]
    )
  }

  @Test
  func `Property holding a tuple converts through the tuple methods`() {
    assertExpansion(
      """
      @Record
      struct Segment {
        var range: (start: Int, end: Int) = (0, 0)
        var points: [(Double, Double)]?
      }
      """,
      expandedSource: """
        struct Segment {
          var range: (start: Int, end: Int) = (0, 0)
          var points: [(Double, Double)]?

          nonisolated public init() {
          }

          nonisolated public init(range: (start: Int, end: Int), points: [(Double, Double)]? = nil) {
            self.range = range
            self.points = points
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["range"] = self.range
            dictionary["points"] = self.points
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "range")
              self._name1 = JavaScriptPropNameID(runtime, string: "points")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { rangeJSValue in
              return rangeJSValue.isUndefined() ? (0, 0) : try JavaScriptValue.decodeTuple(rangeJSValue, labels: ["start", "end"], as: Int.self, Int.self, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { pointsJSValue in
              return try JavaScriptValue.decodeOptional(pointsJSValue, in: runtime, wrapped: { value, runtime in
                  return try JavaScriptValue.decodeArray(value, in: runtime, element: { value, runtime in
                      return try JavaScriptValue.decodeTuple(value, as: Double.self, Double.self, in: runtime)
                    })
                })
            }
            return Self(range: field0, points: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: Segment, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0) { slot, runtime in
              try JavaScriptValue.encodeTuple(value.range as (Int, Int), labels: ["start", "end"], into: slot, in: runtime)
            }
            try object.setProperty(_propNames._name1) { slot, runtime in
              try JavaScriptValue.encodeOptional(value.points, into: slot, in: runtime, wrapped: { value, slot, runtime in
                  try JavaScriptValue.encodeArray(value, into: slot, in: runtime, element: { value, slot, runtime in
                      try JavaScriptValue.encodeTuple(value, into: slot, in: runtime)
                    })
                })
            }
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Segment,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0) { slot, runtime in
              try JavaScriptValue.encodeTuple(value.range as (Int, Int), labels: ["start", "end"], into: slot, in: runtime)
            }
            try object.setProperty(_propNames._name1) { slot, runtime in
              try JavaScriptValue.encodeOptional(value.points, into: slot, in: runtime, wrapped: { value, slot, runtime in
                  try JavaScriptValue.encodeArray(value, into: slot, in: runtime, element: { value, slot, runtime in
                      try JavaScriptValue.encodeTuple(value, into: slot, in: runtime)
                    })
                })
            }
            slot.emplace(object)
          }
        }

        extension Segment: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `A let property with a default value is an error with a fix-it that makes it a var`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var name: String
        let count: Int = 0
      }
      """,
      expandedSource: """
        struct Options {
          var name: String
          let count: Int = 0
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Record property 'count' is a 'let' with a default value, so the synthesized initializer can't set it from JavaScript. Make it a 'var', and the default applies when JavaScript omits the property, or make it 'static' or 'private' to leave it out of the record",
          line: 4,
          column: 3,
          fixIts: [FixItSpec(message: "Replace 'let' with 'var'")]
        )
      ],
      fixedSource: """
        @Record
        struct Options {
          var name: String
          var count: Int = 0
        }
        """
    )
  }

  @Test
  func `A private property without a default value is an error`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var name: String
        private var cache: [String: Int]
        private var note: String?
        private let id = 0
      }
      """,
      expandedSource: """
        struct Options {
          var name: String
          private var cache: [String: Int]
          private var note: String?
          private let id = 0
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Record leaves out the private property 'cache', so the synthesized initializer doesn't set it. Give it a default value, or remove 'private' to make it a record property",
          line: 4,
          column: 15
        )
      ]
    )
  }

  @Test
  func
    `Optional property with a default uses the default when omitted and leaves the memberwise init parameter without a default`()
  {
    assertExpansion(
      """
      @Record
      public struct Options {
        private static let defaultCount = 5
        public var count: Int? = defaultCount
      }
      """,
      expandedSource: """
        public struct Options {
          private static let defaultCount = 5
          public var count: Int? = defaultCount

          nonisolated public init() {
          }

          nonisolated public init(count: Int?) {
            self.count = count
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["count"] = self.count
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "count")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { countJSValue in
              return countJSValue.isUndefined() ? defaultCount : try Int?.decode(countJSValue, in: runtime)
            }
            return Self(count: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.count)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.count)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Optional let and Optional<T> properties are initialized to nil in init()`() {
    assertExpansion(
      """
      @Record
      struct Options {
        let note: String?
        var explicit: Optional<String>
        var sugar: String?
      }
      """,
      expandedSource: """
        struct Options {
          let note: String?
          var explicit: Optional<String>
          var sugar: String?

          nonisolated public init() {
            self.note = nil
            self.explicit = nil
          }

          nonisolated public init(note: String? = nil, explicit: Optional<String> = nil, sugar: String? = nil) {
            self.note = note
            self.explicit = explicit
            self.sugar = sugar
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["note"] = self.note
            dictionary["explicit"] = self.explicit
            dictionary["sugar"] = self.sugar
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "note")
              self._name1 = JavaScriptPropNameID(runtime, string: "explicit")
              self._name2 = JavaScriptPropNameID(runtime, string: "sugar")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { noteJSValue in
              return try String?.decode(noteJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { explicitJSValue in
              return try Optional<String>.decode(explicitJSValue, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { sugarJSValue in
              return try String?.decode(sugarJSValue, in: runtime)
            }
            return Self(note: field0, explicit: field1, sugar: field2)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.note)
            try object.setProperty(_propNames._name1, encoding: value.explicit)
            try object.setProperty(_propNames._name2, encoding: value.sugar)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.note)
            try object.setProperty(_propNames._name1, encoding: value.explicit)
            try object.setProperty(_propNames._name2, encoding: value.sugar)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Stored properties with property observers are included as record fields`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var count: Int = 0 {
          didSet {}
        }
      }
      """,
      expandedSource: """
        struct Options {
          var count: Int = 0 {
            didSet {}
          }

          nonisolated public init() {
          }

          nonisolated public init(count: Int) {
            self.count = count
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["count"] = self.count
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "count")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { countJSValue in
              return countJSValue.isUndefined() ? 0 : try Int.decode(countJSValue, in: runtime)
            }
            return Self(count: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.count)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.count)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Private Optional<T> and private observed properties without defaults are diagnosed`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var name: String
        private var explicit: Optional<String>
        private var observed: Int {
          didSet {}
        }
      }
      """,
      expandedSource: """
        struct Options {
          var name: String
          private var explicit: Optional<String>
          private var observed: Int {
            didSet {}
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Record leaves out the private property 'explicit', so the synthesized initializer doesn't set it. Give it a default value, or remove 'private' to make it a record property",
          line: 4,
          column: 15
        ),
        DiagnosticSpec(
          message:
            "@Record leaves out the private property 'observed', so the synthesized initializer doesn't set it. Give it a default value, or remove 'private' to make it a record property",
          line: 5,
          column: 15
        ),
      ]
    )
  }

  @Test
  func `Private bindings sharing an optional type annotation produce no diagnostic`() {
    assertExpansion(
      """
      @Record
      struct Options {
        var count: Int = 0
        private var a, b, c: String?
      }
      """,
      expandedSource: """
        struct Options {
          var count: Int = 0
          private var a, b, c: String?

          nonisolated public init() {
          }

          nonisolated public init(count: Int) {
            self.count = count
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["count"] = self.count
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "count")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { countJSValue in
              return countJSValue.isUndefined() ? 0 : try Int.decode(countJSValue, in: runtime)
            }
            return Self(count: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: Options, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.count)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Options,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.count)
            slot.emplace(object)
          }
        }

        extension Options: nonisolated Record {
        }
        """
    )
  }

  @Test
  func
    `An unset private property is still diagnosed when only the memberwise init is hand-written and init() is synthesized`()
  {
    assertExpansion(
      """
      @Record
      struct Options {
        var count: Int = 0
        private var cache: Int

        init(count: Int) {
          self.count = count
          self.cache = 0
        }
      }
      """,
      expandedSource: """
        struct Options {
          var count: Int = 0
          private var cache: Int

          init(count: Int) {
            self.count = count
            self.cache = 0
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Record leaves out the private property 'cache', so the synthesized initializer doesn't set it. Give it a default value, or remove 'private' to make it a record property",
          line: 4,
          column: 15
        )
      ]
    )
  }

  @Test
  func `Escaped inout, underscore, and non-ASCII raw identifiers keep backticks in call labels`() {
    assertExpansion(
      """
      @Record
      struct SpecialLabels {
        var `inout`: Int = 0
        var `_`: Int = 1
        var `x²`: Int = 2
      }
      """,
      expandedSource: """
        struct SpecialLabels {
          var `inout`: Int = 0
          var `_`: Int = 1
          var `x²`: Int = 2

          nonisolated public init() {
          }

          nonisolated public init(`inout`: Int, `_`: Int, `x²`: Int) {
            self.`inout` = `inout`
            self.`_` = `_`
            self.`x²` = `x²`
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["inout"] = self.`inout`
            dictionary["_"] = self.`_`
            dictionary["x²"] = self.`x²`
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "inout")
              self._name1 = JavaScriptPropNameID(runtime, string: "_")
              self._name2 = JavaScriptPropNameID(runtime, string: "x²")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { `inoutJSValue` in
              return `inoutJSValue`.isUndefined() ? 0 : try Int.decode(`inoutJSValue`, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { `_JSValue` in
              return `_JSValue`.isUndefined() ? 1 : try Int.decode(`_JSValue`, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { `x²JSValue` in
              return `x²JSValue`.isUndefined() ? 2 : try Int.decode(`x²JSValue`, in: runtime)
            }
            return Self(`inout`: field0, `_`: field1, `x²`: field2)
          }

          @JavaScriptActor
          public static func encode(_ value: SpecialLabels, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.`inout`)
            try object.setProperty(_propNames._name1, encoding: value.`_`)
            try object.setProperty(_propNames._name2, encoding: value.`x²`)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: SpecialLabels,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.`inout`)
            try object.setProperty(_propNames._name1, encoding: value.`_`)
            try object.setProperty(_propNames._name2, encoding: value.`x²`)
            slot.emplace(object)
          }
        }

        extension SpecialLabels: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Default values referencing decode local names disambiguate synthesized locals`() {
    assertExpansion(
      """
      @Record
      struct Config {
        static let value = 10
        static let object = "obj"
        static let runtime = "rt"
        static let field0 = 99
        var a: Int = value
        var b: String = object
        var c: String = runtime
        var d: Int = field0
      }
      """,
      expandedSource: """
        struct Config {
          static let value = 10
          static let object = "obj"
          static let runtime = "rt"
          static let field0 = 99
          var a: Int = value
          var b: String = object
          var c: String = runtime
          var d: Int = field0

          nonisolated public init() {
          }

          nonisolated public init(a: Int, b: String, c: String, d: Int) {
            self.a = a
            self.b = b
            self.c = c
            self.d = d
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["a"] = self.a
            dictionary["b"] = self.b
            dictionary["c"] = self.c
            dictionary["d"] = self.d
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID
            let _name3: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "a")
              self._name1 = JavaScriptPropNameID(runtime, string: "b")
              self._name2 = JavaScriptPropNameID(runtime, string: "c")
              self._name3 = JavaScriptPropNameID(runtime, string: "d")
            }
          }

          @JavaScriptActor
          public static func decode(_ value1: borrowing JavaScriptBorrowedValue, in runtime1: borrowing JavaScriptRuntime) throws -> Self {
            let object1 = try value1.asObject(in: runtime1)
            let _propNames = runtime1.cached(_PropNames._key) {
              return _PropNames(runtime1)
            }
            let field01 = try object1.withBorrowedProperty(_propNames._name0) { aJSValue in
              return aJSValue.isUndefined() ? value : try Int.decode(aJSValue, in: runtime1)
            }
            let field1 = try object1.withBorrowedProperty(_propNames._name1) { bJSValue in
              return bJSValue.isUndefined() ? object : try String.decode(bJSValue, in: runtime1)
            }
            let field2 = try object1.withBorrowedProperty(_propNames._name2) { cJSValue in
              return cJSValue.isUndefined() ? runtime : try String.decode(cJSValue, in: runtime1)
            }
            let field3 = try object1.withBorrowedProperty(_propNames._name3) { dJSValue in
              return dJSValue.isUndefined() ? field0 : try Int.decode(dJSValue, in: runtime1)
            }
            return Self(a: field01, b: field1, c: field2, d: field3)
          }

          @JavaScriptActor
          public static func encode(_ value: Config, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.a)
            try object.setProperty(_propNames._name1, encoding: value.b)
            try object.setProperty(_propNames._name2, encoding: value.c)
            try object.setProperty(_propNames._name3, encoding: value.d)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Config,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.a)
            try object.setProperty(_propNames._name1, encoding: value.b)
            try object.setProperty(_propNames._name2, encoding: value.c)
            try object.setProperty(_propNames._name3, encoding: value.d)
            slot.emplace(object)
          }
        }

        extension Config: nonisolated Record {
        }
        """
    )
  }

  @Test
  func
    `Separate-extension Record conformance, private(set), shared multi-binding type, and type-name assertion shadowing`()
  {
    assertExpansion(
      """
      @Record
      public struct Entry {
        public private(set) var id: String
        public var x, y: Int
        public var URL: URL
        public var Foundation: MyType
        public var link: Foundation.URL
      }
      """,
      expandedSource: """
        public struct Entry {
          public private(set) var id: String
          public var x, y: Int
          public var URL: URL
          public var Foundation: MyType
          public var link: Foundation.URL

          private func _assertTypesConformance() {
            func URL(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type0 = URL
            URL(_Type0.self)
            func Foundation(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            Foundation(MyType.self)
            func link(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type1 = Foundation.URL
            link(_Type1.self)
          }

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(id: String, x: Int, y: Int, URL: URL, Foundation: MyType, link: Foundation.URL) {
            self.id = id
            self.x = x
            self.y = y
            self.URL = URL
            self.Foundation = Foundation
            self.link = link
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["id"] = self.id
            dictionary["x"] = self.x
            dictionary["y"] = self.y
            dictionary["URL"] = self.URL
            dictionary["Foundation"] = self.Foundation
            dictionary["link"] = self.link
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID
            let _name3: JavaScriptPropNameID
            let _name4: JavaScriptPropNameID
            let _name5: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "id")
              self._name1 = JavaScriptPropNameID(runtime, string: "x")
              self._name2 = JavaScriptPropNameID(runtime, string: "y")
              self._name3 = JavaScriptPropNameID(runtime, string: "URL")
              self._name4 = JavaScriptPropNameID(runtime, string: "Foundation")
              self._name5 = JavaScriptPropNameID(runtime, string: "link")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { idJSValue in
              guard !idJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("id")
              }
              return try String.decode(idJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { xJSValue in
              guard !xJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("x")
              }
              return try Int.decode(xJSValue, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { yJSValue in
              guard !yJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("y")
              }
              return try Int.decode(yJSValue, in: runtime)
            }
            let field3 = try object.withBorrowedProperty(_propNames._name3) { URLJSValue in
              typealias _FieldType = URL
              guard !URLJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("URL")
              }
              return try _FieldType.decode(URLJSValue, in: runtime)
            }
            let field4 = try object.withBorrowedProperty(_propNames._name4) { FoundationJSValue in
              guard !FoundationJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("Foundation")
              }
              return try MyType.decode(FoundationJSValue, in: runtime)
            }
            let field5 = try object.withBorrowedProperty(_propNames._name5) { linkJSValue in
              typealias _FieldType = Foundation.URL
              guard !linkJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("link")
              }
              return try _FieldType.decode(linkJSValue, in: runtime)
            }
            return Self(id: field0, x: field1, y: field2, URL: field3, Foundation: field4, link: field5)
          }

          @JavaScriptActor
          public static func encode(_ value: Entry, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.id)
            try object.setProperty(_propNames._name1, encoding: value.x)
            try object.setProperty(_propNames._name2, encoding: value.y)
            try object.setProperty(_propNames._name3, encoding: value.URL)
            try object.setProperty(_propNames._name4, encoding: value.Foundation)
            try object.setProperty(_propNames._name5, encoding: value.link)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Entry,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.id)
            try object.setProperty(_propNames._name1, encoding: value.x)
            try object.setProperty(_propNames._name2, encoding: value.y)
            try object.setProperty(_propNames._name3, encoding: value.URL)
            try object.setProperty(_propNames._name4, encoding: value.Foundation)
            try object.setProperty(_propNames._name5, encoding: value.link)
            slot.emplace(object)
          }
        }
        """,
      conformances: []
    )
  }

  @Test
  func `Overloaded and async author inits still synthesize memberwise and default inits, and escaped _ matches`() {
    assertExpansion(
      """
      @Record
      struct User {
        var name: String
        var `_`: Int = 0
        init(name: Int, `_`: Int) { self.name = "\\(name)"; self.`_` = `_` }
        init() async { self.name = "" }
        init(name: String, `_`: Int) async { self.name = name; self.`_` = `_` }
      }
      """,
      expandedSource: """
        struct User {
          var name: String
          var `_`: Int = 0
          init(name: Int, `_`: Int) { self.name = "\\(name)"; self.`_` = `_` }
          init() async { self.name = "" }
          init(name: String, `_`: Int) async { self.name = name; self.`_` = `_` }

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(name: String, `_`: Int) {
            self.name = name
            self.`_` = `_`
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            dictionary["_"] = self.`_`
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
              self._name1 = JavaScriptPropNameID(runtime, string: "_")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { `_JSValue` in
              return `_JSValue`.isUndefined() ? 0 : try Int.decode(`_JSValue`, in: runtime)
            }
            return Self(name: field0, `_`: field1)
          }

          @JavaScriptActor
          public static func encode(_ value: User, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            try object.setProperty(_propNames._name1, encoding: value.`_`)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: User,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            try object.setProperty(_propNames._name1, encoding: value.`_`)
            slot.emplace(object)
          }
        }

        extension User: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Failable or throwing matching inits, tuple destructuring, and Void properties are diagnosed`() {
    assertExpansion(
      """
      @Record
      struct BadInits {
        var name: String = ""
        init?() { nil }
        init(name: String) throws { self.name = name }
      }
      """,
      expandedSource: """
        struct BadInits {
          var name: String = ""
          init?() { nil }
          init(name: String) throws { self.name = name }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Record needs a non-failable, non-throwing 'init()' to conform to 'Record'",
          line: 4,
          column: 7
        ),
        DiagnosticSpec(
          message:
            "@Record calls this initializer synchronously without 'try' when decoding from JavaScript, so it can't be failable or throwing",
          line: 5,
          column: 22
        ),
      ]
    )

    assertExpansion(
      """
      @Record
      struct TupleDestructuring {
        var (x, y) = (0, 0)
      }
      """,
      expandedSource: """
        struct TupleDestructuring {
          var (x, y) = (0, 0)
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Record does not support tuple-destructuring properties. Declare each property separately",
          line: 1,
          column: 1
        )
      ]
    )

    assertExpansion(
      """
      @Record
      struct EmptyField {
        var empty: ()
      }
      """,
      expandedSource: """
        struct EmptyField {
          var empty: ()
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Record property 'empty' can't be typed '()': 'Void' has no value to convert to or from JavaScript",
          line: 3,
          column: 14
        )
      ]
    )
  }

  @Test
  func `Tuple, generic free-form, private member, _Type0, and backticked defaultJSValue shadowing are avoided`() {
    assertExpansion(
      """
      @Record
      struct Complex {
        static let defaultJSValue = 1
        private var Extra = ""
        var _Type0: MyType
        var Point: Point
        var segment: (Point, Point)
        var nested: ((Point, Point), Point)
        var String: String
        var freeForm: [[String: Any]]
        var extra: Extra
        var `default`: Int = defaultJSValue
      }
      """,
      expandedSource: """
        struct Complex {
          static let defaultJSValue = 1
          private var Extra = ""
          var _Type0: MyType
          var Point: Point
          var segment: (Point, Point)
          var nested: ((Point, Point), Point)
          var String: String
          var freeForm: [[String: Any]]
          var extra: Extra
          var `default`: Int = defaultJSValue

          private func _assertTypesConformance() {
            func _Type0(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            _Type0(MyType.self)
            func Point(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type1 = Point
            Point(_Type1.self)
            func segment(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type2 = Point
            segment(_Type2.self)
            func nested(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type3 = Point
            nested(_Type3.self)
            func extra(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type4 = Extra
            extra(_Type4.self)
          }

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(_Type0: MyType, Point: Point, segment: (Point, Point), nested: ((Point, Point), Point), String: String, freeForm: [[String: Any]], extra: Extra, `default`: Int) {
            self._Type0 = _Type0
            self.Point = Point
            self.segment = segment
            self.nested = nested
            self.String = String
            self.freeForm = freeForm
            self.extra = extra
            self.`default` = `default`
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException("\\(Self.self)")
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["_Type0"] = self._Type0
            dictionary["Point"] = self.Point
            dictionary["segment"] = self.segment
            dictionary["nested"] = self.nested
            dictionary["String"] = self.String
            dictionary["freeForm"] = self.freeForm
            dictionary["extra"] = self.extra
            dictionary["default"] = self.`default`
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID
            let _name1: JavaScriptPropNameID
            let _name2: JavaScriptPropNameID
            let _name3: JavaScriptPropNameID
            let _name4: JavaScriptPropNameID
            let _name5: JavaScriptPropNameID
            let _name6: JavaScriptPropNameID
            let _name7: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "_Type0")
              self._name1 = JavaScriptPropNameID(runtime, string: "Point")
              self._name2 = JavaScriptPropNameID(runtime, string: "segment")
              self._name3 = JavaScriptPropNameID(runtime, string: "nested")
              self._name4 = JavaScriptPropNameID(runtime, string: "String")
              self._name5 = JavaScriptPropNameID(runtime, string: "freeForm")
              self._name6 = JavaScriptPropNameID(runtime, string: "extra")
              self._name7 = JavaScriptPropNameID(runtime, string: "default")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { _Type0JSValue in
              guard !_Type0JSValue.isUndefined() else {
                throw RecordPropertyRequiredException("_Type0")
              }
              return try MyType.decode(_Type0JSValue, in: runtime)
            }
            let field1 = try object.withBorrowedProperty(_propNames._name1) { PointJSValue in
              typealias _FieldType = Point
              guard !PointJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("Point")
              }
              return try _FieldType.decode(PointJSValue, in: runtime)
            }
            let field2 = try object.withBorrowedProperty(_propNames._name2) { segmentJSValue in
              typealias _FieldType = Point
              guard !segmentJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("segment")
              }
              return try JavaScriptValue.decodeTuple(segmentJSValue, as: _FieldType.self, _FieldType.self, in: runtime)
            }
            let field3 = try object.withBorrowedProperty(_propNames._name3) { nestedJSValue in
              typealias _FieldType = Point
              guard !nestedJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("nested")
              }
              return try JavaScriptValue.decodeTuple(nestedJSValue, in: runtime, { value, runtime in
                  return try JavaScriptValue.decodeTuple(value, as: _FieldType.self, _FieldType.self, in: runtime)
                }, { value, runtime in
                  return try _FieldType.decode(value, in: runtime)
                })
            }
            let field4 = try object.withBorrowedProperty(_propNames._name4) { StringJSValue in
              typealias _FieldType = String
              guard !StringJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("String")
              }
              return try _FieldType.decode(StringJSValue, in: runtime)
            }
            let field5 = try object.withBorrowedProperty(_propNames._name5) { freeFormJSValue in
              typealias _FieldType = [[String: Any]]
              guard !freeFormJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("freeForm")
              }
              return try JavaScriptValue.decodeAny(freeFormJSValue.copied(in: runtime), as: _FieldType.self, in: runtime)
            }
            let field6 = try object.withBorrowedProperty(_propNames._name6) { extraJSValue in
              typealias _FieldType = Extra
              guard !extraJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("extra")
              }
              return try _FieldType.decode(extraJSValue, in: runtime)
            }
            let field7 = try object.withBorrowedProperty(_propNames._name7) { `defaultJSValue1` in
              return `defaultJSValue1`.isUndefined() ? defaultJSValue : try Int.decode(`defaultJSValue1`, in: runtime)
            }
            return Self(_Type0: field0, Point: field1, segment: field2, nested: field3, String: field4, freeForm: field5, extra: field6, default: field7)
          }

          @JavaScriptActor
          public static func encode(_ value: Complex, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            typealias _FieldType = Point
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value._Type0)
            try object.setProperty(_propNames._name1, encoding: value.Point)
            try object.setProperty(_propNames._name2) { slot, runtime in
              try JavaScriptValue.encodeTuple(value.segment, into: slot, in: runtime)
            }
            try object.setProperty(_propNames._name3) { slot, runtime in
              try JavaScriptValue.encodeTuple(value.nested, into: slot, in: runtime, { value, slot, runtime in
                  try JavaScriptValue.encodeTuple(value, into: slot, in: runtime)
                }, { value, slot, runtime in
                  try _FieldType.encode(value, into: slot, in: runtime)
                })
            }
            try object.setProperty(_propNames._name4, encoding: value.String)
            object.setProperty(_propNames._name5, value: try JavaScriptValue.encodeAny(value.freeForm as Any, in: runtime))
            try object.setProperty(_propNames._name6, encoding: value.extra)
            try object.setProperty(_propNames._name7, encoding: value.`default`)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: Complex,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            typealias _FieldType = Point
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value._Type0)
            try object.setProperty(_propNames._name1, encoding: value.Point)
            try object.setProperty(_propNames._name2) { slot, runtime in
              try JavaScriptValue.encodeTuple(value.segment, into: slot, in: runtime)
            }
            try object.setProperty(_propNames._name3) { slot, runtime in
              try JavaScriptValue.encodeTuple(value.nested, into: slot, in: runtime, { value, slot, runtime in
                  try JavaScriptValue.encodeTuple(value, into: slot, in: runtime)
                }, { value, slot, runtime in
                  try _FieldType.encode(value, into: slot, in: runtime)
                })
            }
            try object.setProperty(_propNames._name4, encoding: value.String)
            object.setProperty(_propNames._name5, value: try JavaScriptValue.encodeAny(value.freeForm as Any, in: runtime))
            try object.setProperty(_propNames._name6, encoding: value.extra)
            try object.setProperty(_propNames._name7, encoding: value.`default`)
            slot.emplace(object)
          }
        }

        extension Complex: nonisolated Record {
        }
        """
    )
  }

  @Test
  func `Ownership specifiers match author memberwise init while variadic and inout inits stay distinct`() {
    assertExpansion(
      """
      @Record
      struct BorrowingInit {
        var name: String
        init(name: borrowing String) { self.name = name }
        init(name: String...) throws { self.name = name.joined() }
      }
      """,
      expandedSource: """
        struct BorrowingInit {
          var name: String
          init(name: borrowing String) { self.name = name }
          init(name: String...) throws { self.name = name.joined() }

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            return Self(name: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: BorrowingInit, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: BorrowingInit,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            slot.emplace(object)
          }
        }

        extension BorrowingInit: nonisolated Record {
        }
        """
    )

    assertExpansion(
      """
      @Record
      struct VariadicAndInoutOverloads {
        var name: String
        init(name: String...) { self.name = name.joined() }
        init(name: inout String) { self.name = name }
      }
      """,
      expandedSource: """
        struct VariadicAndInoutOverloads {
          var name: String
          init(name: String...) { self.name = name.joined() }
          init(name: inout String) { self.name = name }

          nonisolated public init() {
            fatalError("\\(Self.self) has required properties and cannot be created with init(); create it from JavaScript or with its memberwise initializer")
          }

          nonisolated public init(name: String) {
            self.name = name
          }

          @JavaScriptActor
          public static func from(object: borrowing JavaScriptObject, appContext: AppContext) throws -> Self {
            let runtime = try appContext.runtime
            return try object.asValue().withBorrowedValue(in: runtime) { borrowedValue in
              return try decode(borrowedValue, in: runtime)
            }
          }

          nonisolated public static func from(dictionary: [String: Any], appContext: AppContext) throws -> Self {
            throw RecordDictionaryConversionException(String(describing: Self.self))
          }

          nonisolated public func toDictionary(appContext: AppContext? = nil) -> [String: Any] {
            var dictionary: [String: Any] = [:]
            dictionary["name"] = self.name
            return dictionary
          }

          @JavaScriptActor
          public func toObject(appContext: AppContext) throws -> JavaScriptObject {
            return try Self.encode(self, in: appContext.runtime).asObject()
          }

          nonisolated private final class _PropNames {
            static let _key = JavaScriptRuntime.Cache.Key<_PropNames>()

            let _name0: JavaScriptPropNameID

            init(_ runtime: borrowing JavaScriptRuntime) {
              self._name0 = JavaScriptPropNameID(runtime, string: "name")
            }
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let object = try value.asObject(in: runtime)
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            let field0 = try object.withBorrowedProperty(_propNames._name0) { nameJSValue in
              guard !nameJSValue.isUndefined() else {
                throw RecordPropertyRequiredException("name")
              }
              return try String.decode(nameJSValue, in: runtime)
            }
            return Self(name: field0)
          }

          @JavaScriptActor
          public static func encode(_ value: VariadicAndInoutOverloads, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            return object.takeValue()
          }

          @JavaScriptActor
          public static func encode(
            _ value: VariadicAndInoutOverloads,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            let object = runtime.createObject()
            let _propNames = runtime.cached(_PropNames._key) {
              return _PropNames(runtime)
            }
            try object.setProperty(_propNames._name0, encoding: value.name)
            slot.emplace(object)
          }
        }

        extension VariadicAndInoutOverloads: nonisolated Record {
        }
        """
    )
  }
}
