import ExpoModulesMacrosCore
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let unionMacroSpecs: [String: MacroSpec] = [
  "Union": MacroSpec(type: UnionMacro.self, conformances: ["JavaScriptDecodable", "JavaScriptEncodable"])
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
    macroSpecs: unionMacroSpecs,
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

@Suite("@Union macro")
struct UnionMacroTests {
  @Test
  func `Cases decode in declaration order and encode through their payload type`() {
    assertExpansion(
      """
      @Union
      enum Source {
        case text(String)
        case options(SourceOptions)
      }
      """,
      expandedSource: """
        enum Source {
          case text(String)
          case options(SourceOptions)

          private func _assertTypesConformance() {
            func options(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            options(SourceOptions.self)
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [String.decodableKinds, SourceOptions.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .text(payload)
              } catch {
              }
            }
            if SourceOptions.decodableKinds.contains(kind) {
              do {
                let payload = try SourceOptions.decode(value, in: runtime)
                return .options(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: value.copied(in: runtime).kind.rawValue, expected: ["String", "SourceOptions"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .text(let payload):
              return try String.encode(payload, in: runtime)
            case .options(let payload):
              return try SourceOptions.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .text(let payload):
              try String.encode(payload, into: slot, in: runtime)
            case .options(let payload):
              try SourceOptions.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .text(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated public func `as`(_ type: SourceOptions.Type) throws -> SourceOptions {
            if case .options(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: _payloadTypeName, expected: ["SourceOptions"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .text:
              return "String"
            case .options:
              return "SourceOptions"
            }
          }
        }

        extension Source: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Primitive-only payloads emit no conformance assertion`() {
    assertExpansion(
      """
      @Union
      enum Size {
        case named(String)
        case points(Double)
      }
      """,
      expandedSource: """
        enum Size {
          case named(String)
          case points(Double)

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [String.decodableKinds, Double.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .named(payload)
              } catch {
              }
            }
            if Double.decodableKinds.contains(kind) {
              do {
                let payload = try Double.decode(value, in: runtime)
                return .points(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Size", received: value.copied(in: runtime).kind.rawValue, expected: ["String", "Double"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .named(let payload):
              return try String.encode(payload, in: runtime)
            case .points(let payload):
              return try Double.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .named(let payload):
              try String.encode(payload, into: slot, in: runtime)
            case .points(let payload):
              try Double.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .named(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Size", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated public func `as`(_ type: Double.Type) throws -> Double {
            if case .points(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Size", received: _payloadTypeName, expected: ["Double"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .named:
              return "String"
            case .points:
              return "Double"
            }
          }
        }

        extension Size: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Payloads of nested arrays and sets of primitives emit no conformance assertion`() {
    assertExpansion(
      """
      @Union
      enum Selection {
        case grid([[Int]])
        case tags(Set<String>)
      }
      """,
      expandedSource: """
        enum Selection {
          case grid([[Int]])
          case tags(Set<String>)

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [[[Int]].decodableKinds, Set<String>.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if [[Int]].decodableKinds.contains(kind) {
              do {
                let payload = try [[Int]].decode(value, in: runtime)
                return .grid(payload)
              } catch {
              }
            }
            if Set<String>.decodableKinds.contains(kind) {
              do {
                let payload = try Set<String>.decode(value, in: runtime)
                return .tags(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Selection", received: value.copied(in: runtime).kind.rawValue, expected: ["[[Int]]", "Set<String>"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .grid(let payload):
              return try [[Int]].encode(payload, in: runtime)
            case .tags(let payload):
              return try Set<String>.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .grid(let payload):
              try [[Int]].encode(payload, into: slot, in: runtime)
            case .tags(let payload):
              try Set<String>.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: [[Int]].Type) throws -> [[Int]] {
            if case .grid(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Selection", received: _payloadTypeName, expected: ["[[Int]]"]))
          }

          nonisolated public func `as`(_ type: Set<String>.Type) throws -> Set<String> {
            if case .tags(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Selection", received: _payloadTypeName, expected: ["Set<String>"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .grid:
              return "[[Int]]"
            case .tags:
              return "Set<String>"
            }
          }
        }

        extension Selection: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Composed payload types are decoded, encoded, and asserted verbatim`() {
    assertExpansion(
      """
      @Union
      enum Input {
        case single(Point)
        case many([Point])
        case keyed([String: Point])
        case maybe(Int?)
      }
      """,
      expandedSource: """
        enum Input {
          case single(Point)
          case many([Point])
          case keyed([String: Point])
          case maybe(Int?)

          private func _assertTypesConformance() {
            func single(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            single(Point.self)
            func many(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            many([Point].self)
            func keyed(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            keyed([String: Point].self)
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [Point.decodableKinds, [Point].decodableKinds, [String: Point].decodableKinds, Int?.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if Point.decodableKinds.contains(kind) {
              do {
                let payload = try Point.decode(value, in: runtime)
                return .single(payload)
              } catch {
              }
            }
            if [Point].decodableKinds.contains(kind) {
              do {
                let payload = try [Point].decode(value, in: runtime)
                return .many(payload)
              } catch {
              }
            }
            if [String: Point].decodableKinds.contains(kind) {
              do {
                let payload = try [String: Point].decode(value, in: runtime)
                return .keyed(payload)
              } catch {
              }
            }
            if Int?.decodableKinds.contains(kind) {
              do {
                let payload = try Int?.decode(value, in: runtime)
                return .maybe(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Input", received: value.copied(in: runtime).kind.rawValue, expected: ["Point", "[Point]", "[String: Point]", "Int?"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .single(let payload):
              return try Point.encode(payload, in: runtime)
            case .many(let payload):
              return try [Point].encode(payload, in: runtime)
            case .keyed(let payload):
              return try [String: Point].encode(payload, in: runtime)
            case .maybe(let payload):
              return try Int?.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .single(let payload):
              try Point.encode(payload, into: slot, in: runtime)
            case .many(let payload):
              try [Point].encode(payload, into: slot, in: runtime)
            case .keyed(let payload):
              try [String: Point].encode(payload, into: slot, in: runtime)
            case .maybe(let payload):
              try Int?.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: Point.Type) throws -> Point {
            if case .single(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Input", received: _payloadTypeName, expected: ["Point"]))
          }

          nonisolated public func `as`(_ type: [Point].Type) throws -> [Point] {
            if case .many(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Input", received: _payloadTypeName, expected: ["[Point]"]))
          }

          nonisolated public func `as`(_ type: [String: Point].Type) throws -> [String: Point] {
            if case .keyed(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Input", received: _payloadTypeName, expected: ["[String: Point]"]))
          }

          nonisolated public func `as`(_ type: Int?.Type) throws -> Int? {
            if case .maybe(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Input", received: _payloadTypeName, expected: ["Int?"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .single:
              return "Point"
            case .many:
              return "[Point]"
            case .keyed:
              return "[String: Point]"
            case .maybe:
              return "Int?"
            }
          }
        }

        extension Input: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `A labeled associated value is constructed with its label`() {
    assertExpansion(
      """
      @Union
      enum Reference {
        case id(value: Int)
        case name(_ value: String)
      }
      """,
      expandedSource: """
        enum Reference {
          case id(value: Int)
          case name(_ value: String)

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [Int.decodableKinds, String.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if Int.decodableKinds.contains(kind) {
              do {
                let payload = try Int.decode(value, in: runtime)
                return .id(value: payload)
              } catch {
              }
            }
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .name(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Reference", received: value.copied(in: runtime).kind.rawValue, expected: ["Int", "String"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .id(let payload):
              return try Int.encode(payload, in: runtime)
            case .name(let payload):
              return try String.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .id(let payload):
              try Int.encode(payload, into: slot, in: runtime)
            case .name(let payload):
              try String.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: Int.Type) throws -> Int {
            if case .id(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Reference", received: _payloadTypeName, expected: ["Int"]))
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .name(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Reference", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .id:
              return "Int"
            case .name:
              return "String"
            }
          }
        }

        extension Reference: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Several elements in one case declaration are separate alternatives`() {
    assertExpansion(
      """
      @Union
      enum Scalar {
        case flag(Bool), count(Int)
      }
      """,
      expandedSource: """
        enum Scalar {
          case flag(Bool), count(Int)

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [Bool.decodableKinds, Int.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if Bool.decodableKinds.contains(kind) {
              do {
                let payload = try Bool.decode(value, in: runtime)
                return .flag(payload)
              } catch {
              }
            }
            if Int.decodableKinds.contains(kind) {
              do {
                let payload = try Int.decode(value, in: runtime)
                return .count(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Scalar", received: value.copied(in: runtime).kind.rawValue, expected: ["Bool", "Int"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .flag(let payload):
              return try Bool.encode(payload, in: runtime)
            case .count(let payload):
              return try Int.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .flag(let payload):
              try Bool.encode(payload, into: slot, in: runtime)
            case .count(let payload):
              try Int.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: Bool.Type) throws -> Bool {
            if case .flag(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Scalar", received: _payloadTypeName, expected: ["Bool"]))
          }

          nonisolated public func `as`(_ type: Int.Type) throws -> Int {
            if case .count(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Scalar", received: _payloadTypeName, expected: ["Int"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .flag:
              return "Bool"
            case .count:
              return "Int"
            }
          }
        }

        extension Scalar: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Implicitly-unwrapped optional payload normalizes to optional in expressions`() {
    assertExpansion(
      """
      @Union
      enum Slot {
        case record(MyRecord!)
      }
      """,
      expandedSource: """
        enum Slot {
          case record(MyRecord!)

          private func _assertTypesConformance() {
            func record(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            record(MyRecord.self)
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return MyRecord?.decodableKinds
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if MyRecord?.decodableKinds.contains(kind) {
              do {
                let payload = try MyRecord?.decode(value, in: runtime)
                return .record(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Slot", received: value.copied(in: runtime).kind.rawValue, expected: ["MyRecord!"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .record(let payload):
              return try MyRecord?.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .record(let payload):
              try MyRecord?.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: MyRecord?.Type) throws -> MyRecord? {
            if case .record(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Slot", received: _payloadTypeName, expected: ["MyRecord!"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .record:
              return "MyRecord!"
            }
          }
        }

        extension Slot: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Non-case members are ignored`() {
    assertExpansion(
      """
      @Union
      enum Source {
        case text(String)

        static let fallback = Source.text("")

        var isText: Bool {
          if case .text = self { return true }
          return false
        }
      }
      """,
      expandedSource: """
        enum Source {
          case text(String)

          static let fallback = Source.text("")

          var isText: Bool {
            if case .text = self { return true }
            return false
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return String.decodableKinds
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .text(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: value.copied(in: runtime).kind.rawValue, expected: ["String"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .text(let payload):
              return try String.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .text(let payload):
              try String.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .text(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .text:
              return "String"
            }
          }
        }

        extension Source: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Conformances already declared are not repeated`() {
    assertExpansion(
      """
      @Union
      enum Source: JavaScriptDecodable, Sendable {
        case text(String)
      }
      """,
      expandedSource: """
        enum Source: JavaScriptDecodable, Sendable {
          case text(String)

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return String.decodableKinds
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .text(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: value.copied(in: runtime).kind.rawValue, expected: ["String"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .text(let payload):
              return try String.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .text(let payload):
              try String.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .text(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .text:
              return "String"
            }
          }
        }

        extension Source: nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Both conformances already declared emit no extension`() {
    assertExpansion(
      """
      @Union
      enum Source: JavaScriptDecodable, JavaScriptEncodable {
        case text(String)
      }
      """,
      expandedSource: """
        enum Source: JavaScriptDecodable, JavaScriptEncodable {
          case text(String)

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return String.decodableKinds
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .text(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: value.copied(in: runtime).kind.rawValue, expected: ["String"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .text(let payload):
              return try String.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .text(let payload):
              try String.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .text(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .text:
              return "String"
            }
          }
        }
        """
    )
  }

  @Test
  func `Applying @Union to a struct produces a diagnostic`() {
    assertExpansion(
      """
      @Union
      struct NotAUnion {
        var value: String
      }
      """,
      expandedSource: """
        struct NotAUnion {
          var value: String
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Union can only be applied to an enum",
          line: 1,
          column: 1
        )
      ]
    )
  }

  @Test
  func `Applying @Union to a generic enum produces a diagnostic`() {
    assertExpansion(
      """
      @Union
      enum Wrapper<T> {
        case value(T)
      }
      """,
      expandedSource: """
        enum Wrapper<T> {
          case value(T)
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union cannot be applied to a generic enum: each case's payload type must be concrete so the macro can select its converter",
          line: 2,
          column: 13
        )
      ]
    )
  }

  @Test
  func `An enum without cases produces a diagnostic`() {
    assertExpansion(
      """
      @Union
      enum Empty {
      }
      """,
      expandedSource: """
        enum Empty {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message: "@Union requires at least one case carrying an associated value",
          line: 1,
          column: 1
        )
      ]
    )
  }

  @Test
  func `A case without an associated value produces a diagnostic on the case`() {
    assertExpansion(
      """
      @Union
      enum Source {
        case text(String)
        case none
      }
      """,
      expandedSource: """
        enum Source {
          case text(String)
          case none
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'none' must carry exactly one associated value: the type this alternative decodes from. A payload-less enum is not a union. Make it a raw-value enum conforming to 'Enumerable' instead",
          line: 4,
          column: 8
        )
      ]
    )
  }

  @Test
  func `A case with several associated values produces a diagnostic on the case`() {
    assertExpansion(
      """
      @Union
      enum Source {
        case pair(String, Int)
      }
      """,
      expandedSource: """
        enum Source {
          case pair(String, Int)
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'pair' must carry exactly one associated value, but has 2. Group them in a @Record type and use it as the single payload",
          line: 3,
          column: 8
        )
      ]
    )
  }

  @Test
  func `A case repeating an earlier payload type produces a diagnostic on the later case`() {
    assertExpansion(
      """
      @Union
      enum Source {
        case text(String)
        case keyed([String : Int])
        case name(String)
        case dictionary([String: Int])
      }
      """,
      expandedSource: """
        enum Source {
          case text(String)
          case keyed([String : Int])
          case name(String)
          case dictionary([String: Int])
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'name' repeats the payload type 'String' of case 'text' and can never be decoded: alternatives are tried in declaration order and the first match wins",
          line: 5,
          column: 8
        ),
        DiagnosticSpec(
          message:
            "@Union case 'dictionary' repeats the payload type '[String: Int]' of case 'keyed' and can never be decoded: alternatives are tried in declaration order and the first match wins",
          line: 6,
          column: 8
        ),
      ]
    )
  }

  @Test
  func `A qualified conformance in the inheritance clause is recognized`() {
    assertExpansion(
      """
      @Union
      enum Source: ExpoModulesJSI.JavaScriptEncodable {
        case text(String)
      }
      """,
      expandedSource: """
        enum Source: ExpoModulesJSI.JavaScriptEncodable {
          case text(String)

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return String.decodableKinds
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .text(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: value.copied(in: runtime).kind.rawValue, expected: ["String"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .text(let payload):
              return try String.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .text(let payload):
              try String.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .text(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Source", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .text:
              return "String"
            }
          }
        }

        extension Source: nonisolated JavaScriptDecodable {
        }
        """
    )
  }

  @Test
  func `A default value on an associated value produces a diagnostic with a fix-it removing it`() {
    assertExpansion(
      """
      @Union
      enum Source {
        case text(String = "")
        case count(Int)
      }
      """,
      expandedSource: """
        enum Source {
          case text(String = "")
          case count(Int)
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'text' cannot give its associated value a default: the payload is always decoded from the JavaScript value, so the default would never apply. Remove '= \"\"'",
          line: 3,
          column: 20,
          fixIts: [FixItSpec(message: "Remove the default value")]
        )
      ],
      fixedSource: """
        @Union
        enum Source {
          case text(String)
          case count(Int)
        }
        """
    )
  }

  @Test
  func `An indirect enum nested in another type extends the qualified type`() {
    assertExpansion(
      """
      struct Outer {
        @Union
        indirect enum Node {
          case leaf(Int)
          case children([Node])
        }
      }
      """,
      expandedSource: """
        struct Outer {
          indirect enum Node {
            case leaf(Int)
            case children([Node])

            private func _assertTypesConformance() {
              func children(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
              }
              children([Node].self)
            }

            nonisolated public static var decodableKinds: JavaScriptValueKinds {
              return [Int.decodableKinds, .object]
            }

            @JavaScriptActor
            public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
              let kind = JavaScriptValueKinds(of: value)
              if Int.decodableKinds.contains(kind) {
                do {
                  let payload = try Int.decode(value, in: runtime)
                  return .leaf(payload)
                } catch {
                }
              }
              if [Node].decodableKinds.contains(kind) {
                do {
                  let payload = try [Node].decode(value, in: runtime)
                  return .children(payload)
                } catch {
                }
              }
              throw Exceptions.UnionCaseMismatch((unionName: "Node", received: value.copied(in: runtime).kind.rawValue, expected: ["Int", "[Node]"]))
            }

            @JavaScriptActor
            public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
              switch value {
              case .leaf(let payload):
                return try Int.encode(payload, in: runtime)
              case .children(let payload):
                return try [Node].encode(payload, in: runtime)
              }
            }

            @JavaScriptActor
            public static func encode(
              _ value: Self,
              into slot: borrowing JavaScriptValue.Slot,
              in runtime: borrowing JavaScriptRuntime
            ) throws {
              switch value {
              case .leaf(let payload):
                try Int.encode(payload, into: slot, in: runtime)
              case .children(let payload):
                try [Node].encode(payload, into: slot, in: runtime)
              }
            }

            nonisolated public func `as`(_ type: Int.Type) throws -> Int {
              if case .leaf(let payload) = self {
                return payload
              }
              throw Exceptions.UnionCaseMismatch((unionName: "Node", received: _payloadTypeName, expected: ["Int"]))
            }

            nonisolated public func `as`(_ type: [Node].Type) throws -> [Node] {
              if case .children(let payload) = self {
                return payload
              }
              throw Exceptions.UnionCaseMismatch((unionName: "Node", received: _payloadTypeName, expected: ["[Node]"]))
            }

            nonisolated private var _payloadTypeName: String {
              switch self {
              case .leaf:
                return "Int"
              case .children:
                return "[Node]"
              }
            }
          }
        }

        extension Outer.Node: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Diagnostics of different kinds are all reported together`() {
    assertExpansion(
      """
      @Union
      enum Source {
        case text(String)
        case none
        case pair(Int, Int)
        case again(String)
      }
      """,
      expandedSource: """
        enum Source {
          case text(String)
          case none
          case pair(Int, Int)
          case again(String)
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'none' must carry exactly one associated value: the type this alternative decodes from. A payload-less enum is not a union. Make it a raw-value enum conforming to 'Enumerable' instead",
          line: 4,
          column: 8
        ),
        DiagnosticSpec(
          message:
            "@Union case 'pair' must carry exactly one associated value, but has 2. Group them in a @Record type and use it as the single payload",
          line: 5,
          column: 8
        ),
        DiagnosticSpec(
          message:
            "@Union case 'again' repeats the payload type 'String' of case 'text' and can never be decoded: alternatives are tried in declaration order and the first match wins",
          line: 6,
          column: 8
        ),
      ]
    )
  }

  @Test
  func `A closure payload produces a diagnostic on the closure type`() {
    assertExpansion(
      """
      @Union
      enum Source {
        case text(String)
        case callback((Int) -> Void)
        case callbacks([() -> Void])
      }
      """,
      expandedSource: """
        enum Source {
          case text(String)
          case callback((Int) -> Void)
          case callbacks([() -> Void])
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'callback' can't carry a closure: the payload is also encoded to JavaScript, and a native closure can't be encoded",
          line: 4,
          column: 17
        ),
        DiagnosticSpec(
          message:
            "@Union case 'callbacks' can't carry a closure: the payload is also encoded to JavaScript, and a native closure can't be encoded",
          line: 5,
          column: 19
        ),
      ]
    )
  }

  @Test
  func `Tuple payload converts through the tuple methods`() {
    assertExpansion(
      """
      @Union
      enum Coordinate {
        case pair((Double, Double))
        case label(String)
      }
      """,
      expandedSource: """
        enum Coordinate {
          case pair((Double, Double))
          case label(String)

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [JavaScriptValueKinds.object, String.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if JavaScriptValueKinds.object.contains(kind) {
              do {
                let payload = try JavaScriptValue.decodeTuple(value, as: Double.self, Double.self, in: runtime)
                return .pair(payload)
              } catch {
              }
            }
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .label(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Coordinate", received: value.copied(in: runtime).kind.rawValue, expected: ["(Double, Double)", "String"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .pair(let payload):
              return try JavaScriptValue.encoding(in: runtime) { slot in
                try JavaScriptValue.encodeTuple(payload, into: slot, in: runtime)
              }
            case .label(let payload):
              return try String.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .pair(let payload):
              try JavaScriptValue.encodeTuple(payload, into: slot, in: runtime)
            case .label(let payload):
              try String.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: (Double, Double).Type) throws -> (Double, Double) {
            if case .pair(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Coordinate", received: _payloadTypeName, expected: ["(Double, Double)"]))
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .label(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Coordinate", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .pair:
              return "(Double, Double)"
            case .label:
              return "String"
            }
          }
        }

        extension Coordinate: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Cases after a JavaScriptValue case or of number types after a Double case are warnings`() {
    assertExpansion(
      """
      @Union
      enum Value {
        case int(Int)
        case double(Swift.Double)
        case float(Float)
        case int32(Int32)
        case any(JavaScriptValue)
        case text(String)
      }
      """,
      expandedSource: """
        enum Value {
          case int(Int)
          case double(Swift.Double)
          case float(Float)
          case int32(Int32)
          case any(JavaScriptValue)
          case text(String)

          private func _assertTypesConformance() {
            func double(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            double(Swift.Double.self)
            func float(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            float(Float.self)
            func int32(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            int32(Int32.self)
            func any(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            any(JavaScriptValue.self)
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [Int.decodableKinds, Swift.Double.decodableKinds, Float.decodableKinds, Int32.decodableKinds, JavaScriptValue.decodableKinds, String.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if Int.decodableKinds.contains(kind) {
              do {
                let payload = try Int.decode(value, in: runtime)
                return .int(payload)
              } catch {
              }
            }
            if Swift.Double.decodableKinds.contains(kind) {
              do {
                let payload = try Swift.Double.decode(value, in: runtime)
                return .double(payload)
              } catch {
              }
            }
            if Float.decodableKinds.contains(kind) {
              do {
                let payload = try Float.decode(value, in: runtime)
                return .float(payload)
              } catch {
              }
            }
            if Int32.decodableKinds.contains(kind) {
              do {
                let payload = try Int32.decode(value, in: runtime)
                return .int32(payload)
              } catch {
              }
            }
            if JavaScriptValue.decodableKinds.contains(kind) {
              do {
                let payload = try JavaScriptValue.decode(value, in: runtime)
                return .any(payload)
              } catch {
              }
            }
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .text(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Value", received: value.copied(in: runtime).kind.rawValue, expected: ["Int", "Swift.Double", "Float", "Int32", "JavaScriptValue", "String"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .int(let payload):
              return try Int.encode(payload, in: runtime)
            case .double(let payload):
              return try Swift.Double.encode(payload, in: runtime)
            case .float(let payload):
              return try Float.encode(payload, in: runtime)
            case .int32(let payload):
              return try Int32.encode(payload, in: runtime)
            case .any(let payload):
              return try JavaScriptValue.encode(payload, in: runtime)
            case .text(let payload):
              return try String.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .int(let payload):
              try Int.encode(payload, into: slot, in: runtime)
            case .double(let payload):
              try Swift.Double.encode(payload, into: slot, in: runtime)
            case .float(let payload):
              try Float.encode(payload, into: slot, in: runtime)
            case .int32(let payload):
              try Int32.encode(payload, into: slot, in: runtime)
            case .any(let payload):
              try JavaScriptValue.encode(payload, into: slot, in: runtime)
            case .text(let payload):
              try String.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: Int.Type) throws -> Int {
            if case .int(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Value", received: _payloadTypeName, expected: ["Int"]))
          }

          nonisolated public func `as`(_ type: Swift.Double.Type) throws -> Swift.Double {
            if case .double(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Value", received: _payloadTypeName, expected: ["Swift.Double"]))
          }

          nonisolated public func `as`(_ type: Float.Type) throws -> Float {
            if case .float(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Value", received: _payloadTypeName, expected: ["Float"]))
          }

          nonisolated public func `as`(_ type: Int32.Type) throws -> Int32 {
            if case .int32(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Value", received: _payloadTypeName, expected: ["Int32"]))
          }

          nonisolated public func `as`(_ type: JavaScriptValue.Type) throws -> JavaScriptValue {
            if case .any(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Value", received: _payloadTypeName, expected: ["JavaScriptValue"]))
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .text(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Value", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .int:
              return "Int"
            case .double:
              return "Swift.Double"
            case .float:
              return "Float"
            case .int32:
              return "Int32"
            case .any:
              return "JavaScriptValue"
            case .text:
              return "String"
            }
          }
        }

        extension Value: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'float' is never decoded: case 'double' is tried first, and 'Double' decodes every JavaScript number, and 'Float' decodes only numbers. Move case 'float' before case 'double'",
          line: 5,
          column: 8,
          severity: .warning,
          notes: [NoteSpec(message: "case 'double' is declared here", line: 4, column: 8)]
        ),
        DiagnosticSpec(
          message:
            "@Union case 'int32' is never decoded: case 'double' is tried first, and 'Double' decodes every JavaScript number, and 'Int32' decodes only numbers. Move case 'int32' before case 'double'",
          line: 6,
          column: 8,
          severity: .warning,
          notes: [NoteSpec(message: "case 'double' is declared here", line: 4, column: 8)]
        ),
        DiagnosticSpec(
          message:
            "@Union case 'text' is never decoded: case 'any' is tried first, and 'JavaScriptValue' decodes every JavaScript value. Move case 'text' before case 'any'",
          line: 8,
          column: 8,
          severity: .warning,
          notes: [NoteSpec(message: "case 'any' is declared here", line: 7, column: 8)]
        ),
      ]
    )
  }

  @Test(arguments: ["Any", "[Any]", "[String: Any]"])
  func `Free-form Any payload produces a diagnostic and omits the extension`(type: String) {
    assertExpansion(
      """
      @Union
      enum Value {
        case payload(\(type))
      }
      """,
      expandedSource: """
        enum Value {
          case payload(\(type))
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'payload' can't carry the free-form type '\(type)': a union discriminates cases through 'JavaScriptDecodable' and 'JavaScriptEncodable', which types holding 'Any' can't conform to. Use a concrete type, a @Record, or 'JavaScriptValue' instead",
          line: 3,
          column: 16
        )
      ]
    )
  }

  @Test
  func `Backticked keyword payload labels unescape regular keywords and keep inout and underscore escaped`() {
    assertExpansion(
      """
      @Union
      enum EscapedLabels {
        case first(`default`: Int)
        case second(`inout`: String)
        case third(`_`: Bool)
      }
      """,
      expandedSource: """
        enum EscapedLabels {
          case first(`default`: Int)
          case second(`inout`: String)
          case third(`_`: Bool)

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [Int.decodableKinds, String.decodableKinds, Bool.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if Int.decodableKinds.contains(kind) {
              do {
                let payload = try Int.decode(value, in: runtime)
                return .first(default: payload)
              } catch {
              }
            }
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .second(`inout`: payload)
              } catch {
              }
            }
            if Bool.decodableKinds.contains(kind) {
              do {
                let payload = try Bool.decode(value, in: runtime)
                return .third(`_`: payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "EscapedLabels", received: value.copied(in: runtime).kind.rawValue, expected: ["Int", "String", "Bool"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .first(let payload):
              return try Int.encode(payload, in: runtime)
            case .second(let payload):
              return try String.encode(payload, in: runtime)
            case .third(let payload):
              return try Bool.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .first(let payload):
              try Int.encode(payload, into: slot, in: runtime)
            case .second(let payload):
              try String.encode(payload, into: slot, in: runtime)
            case .third(let payload):
              try Bool.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: Int.Type) throws -> Int {
            if case .first(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "EscapedLabels", received: _payloadTypeName, expected: ["Int"]))
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .second(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "EscapedLabels", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated public func `as`(_ type: Bool.Type) throws -> Bool {
            if case .third(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "EscapedLabels", received: _payloadTypeName, expected: ["Bool"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .first:
              return "Int"
            case .second:
              return "String"
            case .third:
              return "Bool"
            }
          }
        }

        extension EscapedLabels: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Recursive union payloads omit self-recursion in decodableKinds`() {
    assertExpansion(
      """
      @Union
      indirect enum JSONValue {
        case text(String)
        case array([JSONValue])
        case object([String: JSONValue])
        case optional(JSONValue?)
        case boxed(CustomBox<JSONValue>)
      }
      """,
      expandedSource: """
        indirect enum JSONValue {
          case text(String)
          case array([JSONValue])
          case object([String: JSONValue])
          case optional(JSONValue?)
          case boxed(CustomBox<JSONValue>)

          private func _assertTypesConformance() {
            func array(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            array([JSONValue].self)
            func object(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            object([String: JSONValue].self)
            func optional(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            optional(JSONValue.self)
            func boxed(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            boxed(CustomBox<JSONValue>.self)
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [String.decodableKinds, .object, .null, .undefined, JavaScriptValueKinds.all]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .text(payload)
              } catch {
              }
            }
            if [JSONValue].decodableKinds.contains(kind) {
              do {
                let payload = try [JSONValue].decode(value, in: runtime)
                return .array(payload)
              } catch {
              }
            }
            if [String: JSONValue].decodableKinds.contains(kind) {
              do {
                let payload = try [String: JSONValue].decode(value, in: runtime)
                return .object(payload)
              } catch {
              }
            }
            if JSONValue?.decodableKinds.contains(kind) {
              do {
                let payload = try JSONValue?.decode(value, in: runtime)
                return .optional(payload)
              } catch {
              }
            }
            if CustomBox<JSONValue>.decodableKinds.contains(kind) {
              do {
                let payload = try CustomBox<JSONValue>.decode(value, in: runtime)
                return .boxed(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "JSONValue", received: value.copied(in: runtime).kind.rawValue, expected: ["String", "[JSONValue]", "[String: JSONValue]", "JSONValue?", "CustomBox<JSONValue>"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .text(let payload):
              return try String.encode(payload, in: runtime)
            case .array(let payload):
              return try [JSONValue].encode(payload, in: runtime)
            case .object(let payload):
              return try [String: JSONValue].encode(payload, in: runtime)
            case .optional(let payload):
              return try JSONValue?.encode(payload, in: runtime)
            case .boxed(let payload):
              return try CustomBox<JSONValue>.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .text(let payload):
              try String.encode(payload, into: slot, in: runtime)
            case .array(let payload):
              try [JSONValue].encode(payload, into: slot, in: runtime)
            case .object(let payload):
              try [String: JSONValue].encode(payload, into: slot, in: runtime)
            case .optional(let payload):
              try JSONValue?.encode(payload, into: slot, in: runtime)
            case .boxed(let payload):
              try CustomBox<JSONValue>.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .text(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "JSONValue", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated public func `as`(_ type: [JSONValue].Type) throws -> [JSONValue] {
            if case .array(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "JSONValue", received: _payloadTypeName, expected: ["[JSONValue]"]))
          }

          nonisolated public func `as`(_ type: [String: JSONValue].Type) throws -> [String: JSONValue] {
            if case .object(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "JSONValue", received: _payloadTypeName, expected: ["[String: JSONValue]"]))
          }

          nonisolated public func `as`(_ type: JSONValue?.Type) throws -> JSONValue? {
            if case .optional(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "JSONValue", received: _payloadTypeName, expected: ["JSONValue?"]))
          }

          nonisolated public func `as`(_ type: CustomBox<JSONValue>.Type) throws -> CustomBox<JSONValue> {
            if case .boxed(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "JSONValue", received: _payloadTypeName, expected: ["CustomBox<JSONValue>"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .text:
              return "String"
            case .array:
              return "[JSONValue]"
            case .object:
              return "[String: JSONValue]"
            case .optional:
              return "JSONValue?"
            case .boxed:
              return "CustomBox<JSONValue>"
            }
          }
        }

        extension JSONValue: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Equivalent payload type spellings and Void payloads are diagnosed`() {
    assertExpansion(
      """
      @Union
      enum Duplicates {
        case a(String?)
        case b(Optional<String>)
        case c(String!)
        case d([Int])
        case e(Swift.Array<Swift.Int>)
        case f([String: Int])
        case g(Dictionary<String, Int>)
        case h((Int))
        case i(Int)
        case empty(())
      }
      """,
      expandedSource: """
        enum Duplicates {
          case a(String?)
          case b(Optional<String>)
          case c(String!)
          case d([Int])
          case e(Swift.Array<Swift.Int>)
          case f([String: Int])
          case g(Dictionary<String, Int>)
          case h((Int))
          case i(Int)
          case empty(())
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'b' repeats the payload type 'Optional<String>' of case 'a' and can never be decoded: alternatives are tried in declaration order and the first match wins",
          line: 4,
          column: 8
        ),
        DiagnosticSpec(
          message:
            "@Union case 'c' repeats the payload type 'String!' of case 'a' and can never be decoded: alternatives are tried in declaration order and the first match wins",
          line: 5,
          column: 8
        ),
        DiagnosticSpec(
          message:
            "@Union case 'e' repeats the payload type 'Swift.Array<Swift.Int>' of case 'd' and can never be decoded: alternatives are tried in declaration order and the first match wins",
          line: 7,
          column: 8
        ),
        DiagnosticSpec(
          message:
            "@Union case 'g' repeats the payload type 'Dictionary<String, Int>' of case 'f' and can never be decoded: alternatives are tried in declaration order and the first match wins",
          line: 9,
          column: 8
        ),
        DiagnosticSpec(
          message:
            "@Union case 'i' repeats the payload type 'Int' of case 'h' and can never be decoded: alternatives are tried in declaration order and the first match wins",
          line: 11,
          column: 8
        ),
        DiagnosticSpec(
          message:
            "@Union case 'empty' can't carry '()': 'Void' has no value to decode from JavaScript. Use a concrete payload type instead",
          line: 12,
          column: 14
        ),
      ]
    )
  }

  @Test
  func `Unreachable cases behind optional and parenthesized payloads warn`() {
    assertExpansion(
      """
      @Union
      enum Shadowed {
        case maybeText(String?)
        case text(String)
        case maybeNumber((Double?))
        case small(Int32)
        case optionalSmall(Int32?)
        case any(JavaScriptValue?)
        case flag(Bool)
      }
      """,
      expandedSource: """
        enum Shadowed {
          case maybeText(String?)
          case text(String)
          case maybeNumber((Double?))
          case small(Int32)
          case optionalSmall(Int32?)
          case any(JavaScriptValue?)
          case flag(Bool)

          private func _assertTypesConformance() {
            func small(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            small(Int32.self)
            func optionalSmall(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            optionalSmall(Int32.self)
            func any(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            any(JavaScriptValue.self)
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [String?.decodableKinds, String.decodableKinds, (Double?).decodableKinds, Int32.decodableKinds, Int32?.decodableKinds, JavaScriptValue?.decodableKinds, Bool.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if String?.decodableKinds.contains(kind) {
              do {
                let payload = try String?.decode(value, in: runtime)
                return .maybeText(payload)
              } catch {
              }
            }
            if String.decodableKinds.contains(kind) {
              do {
                let payload = try String.decode(value, in: runtime)
                return .text(payload)
              } catch {
              }
            }
            if (Double?).decodableKinds.contains(kind) {
              do {
                let payload = try (Double?).decode(value, in: runtime)
                return .maybeNumber(payload)
              } catch {
              }
            }
            if Int32.decodableKinds.contains(kind) {
              do {
                let payload = try Int32.decode(value, in: runtime)
                return .small(payload)
              } catch {
              }
            }
            if Int32?.decodableKinds.contains(kind) {
              do {
                let payload = try Int32?.decode(value, in: runtime)
                return .optionalSmall(payload)
              } catch {
              }
            }
            if JavaScriptValue?.decodableKinds.contains(kind) {
              do {
                let payload = try JavaScriptValue?.decode(value, in: runtime)
                return .any(payload)
              } catch {
              }
            }
            if Bool.decodableKinds.contains(kind) {
              do {
                let payload = try Bool.decode(value, in: runtime)
                return .flag(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shadowed", received: value.copied(in: runtime).kind.rawValue, expected: ["String?", "String", "(Double?)", "Int32", "Int32?", "JavaScriptValue?", "Bool"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .maybeText(let payload):
              return try String?.encode(payload, in: runtime)
            case .text(let payload):
              return try String.encode(payload, in: runtime)
            case .maybeNumber(let payload):
              return try (Double?).encode(payload, in: runtime)
            case .small(let payload):
              return try Int32.encode(payload, in: runtime)
            case .optionalSmall(let payload):
              return try Int32?.encode(payload, in: runtime)
            case .any(let payload):
              return try JavaScriptValue?.encode(payload, in: runtime)
            case .flag(let payload):
              return try Bool.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .maybeText(let payload):
              try String?.encode(payload, into: slot, in: runtime)
            case .text(let payload):
              try String.encode(payload, into: slot, in: runtime)
            case .maybeNumber(let payload):
              try (Double?).encode(payload, into: slot, in: runtime)
            case .small(let payload):
              try Int32.encode(payload, into: slot, in: runtime)
            case .optionalSmall(let payload):
              try Int32?.encode(payload, into: slot, in: runtime)
            case .any(let payload):
              try JavaScriptValue?.encode(payload, into: slot, in: runtime)
            case .flag(let payload):
              try Bool.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: String?.Type) throws -> String? {
            if case .maybeText(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shadowed", received: _payloadTypeName, expected: ["String?"]))
          }

          nonisolated public func `as`(_ type: String.Type) throws -> String {
            if case .text(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shadowed", received: _payloadTypeName, expected: ["String"]))
          }

          nonisolated public func `as`(_ type: (Double?).Type) throws -> (Double?) {
            if case .maybeNumber(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shadowed", received: _payloadTypeName, expected: ["(Double?)"]))
          }

          nonisolated public func `as`(_ type: Int32.Type) throws -> Int32 {
            if case .small(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shadowed", received: _payloadTypeName, expected: ["Int32"]))
          }

          nonisolated public func `as`(_ type: Int32?.Type) throws -> Int32? {
            if case .optionalSmall(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shadowed", received: _payloadTypeName, expected: ["Int32?"]))
          }

          nonisolated public func `as`(_ type: JavaScriptValue?.Type) throws -> JavaScriptValue? {
            if case .any(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shadowed", received: _payloadTypeName, expected: ["JavaScriptValue?"]))
          }

          nonisolated public func `as`(_ type: Bool.Type) throws -> Bool {
            if case .flag(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shadowed", received: _payloadTypeName, expected: ["Bool"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .maybeText:
              return "String?"
            case .text:
              return "String"
            case .maybeNumber:
              return "(Double?)"
            case .small:
              return "Int32"
            case .optionalSmall:
              return "Int32?"
            case .any:
              return "JavaScriptValue?"
            case .flag:
              return "Bool"
            }
          }
        }

        extension Shadowed: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'text' is never decoded: case 'maybeText' is tried first, and 'String?' already decodes every value that 'String' can decode. Move case 'text' before case 'maybeText'",
          line: 4,
          column: 8,
          severity: .warning,
          notes: [NoteSpec(message: "case 'maybeText' is declared here", line: 3, column: 8)]
        ),
        DiagnosticSpec(
          message:
            "@Union case 'small' is never decoded: case 'maybeNumber' is tried first, and '(Double?)' decodes every JavaScript number, and 'Int32' decodes only numbers. Move case 'small' before case 'maybeNumber'",
          line: 6,
          column: 8,
          severity: .warning,
          notes: [NoteSpec(message: "case 'maybeNumber' is declared here", line: 5, column: 8)]
        ),
        DiagnosticSpec(
          message:
            "@Union case 'optionalSmall' is never decoded: case 'maybeNumber' is tried first, and '(Double?)' decodes every JavaScript number, null, and undefined, and 'Int32?' decodes only those. Move case 'optionalSmall' before case 'maybeNumber'",
          line: 7,
          column: 8,
          severity: .warning,
          notes: [NoteSpec(message: "case 'maybeNumber' is declared here", line: 5, column: 8)]
        ),
        DiagnosticSpec(
          message:
            "@Union case 'flag' is never decoded: case 'any' is tried first, and 'JavaScriptValue?' decodes every JavaScript value. Move case 'flag' before case 'any'",
          line: 9,
          column: 8,
          severity: .warning,
          notes: [NoteSpec(message: "case 'any' is declared here", line: 8, column: 8)]
        ),
      ]
    )
  }

  @Test
  func `Case named after its payload type avoids shadowing in _assertTypesConformance`() {
    assertExpansion(
      """
      @Union
      enum Resource {
        case URL(URL)
      }
      """,
      expandedSource: """
        enum Resource {
          case URL(URL)

          private func _assertTypesConformance() {
            func URL(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type0 = URL
            URL(_Type0.self)
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            typealias _Payload0 = URL
            return _Payload0.decodableKinds
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            typealias _Payload0 = URL
            let kind = JavaScriptValueKinds(of: value)
            if _Payload0.decodableKinds.contains(kind) {
              do {
                let payload = try _Payload0.decode(value, in: runtime)
                return .URL(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Resource", received: value.copied(in: runtime).kind.rawValue, expected: ["URL"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            typealias _Payload0 = URL
            switch value {
            case .URL(let payload):
              return try _Payload0.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            typealias _Payload0 = URL
            switch value {
            case .URL(let payload):
              try _Payload0.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: URL.Type) throws -> URL {
            if case .URL(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Resource", received: _payloadTypeName, expected: ["URL"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .URL:
              return "URL"
            }
          }
        }

        extension Resource: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Tuple payloads, non-case members, and _Payload0 collisions alias shadowed types`() {
    assertExpansion(
      """
      @Union
      enum Shape {
        private static let Extra = 0
        case _Payload0(Int)
        case Point(Point)
        case segment((Point, Point))
        case nested(((Point, Point), Point))
        case extra(Extra)
      }
      """,
      expandedSource: """
        enum Shape {
          private static let Extra = 0
          case _Payload0(Int)
          case Point(Point)
          case segment((Point, Point))
          case nested(((Point, Point), Point))
          case extra(Extra)

          private func _assertTypesConformance() {
            func Point(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type0 = Point
            Point(_Type0.self)
            func segment(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type1 = Point
            segment(_Type1.self)
            func nested(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type2 = Point
            nested(_Type2.self)
            func extra(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            typealias _Type3 = Extra
            extra(_Type3.self)
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            typealias _Payload1 = Point
            typealias _Payload2 = Extra
            return [Int.decodableKinds, _Payload1.decodableKinds, JavaScriptValueKinds.object, JavaScriptValueKinds.object, _Payload2.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            typealias _Payload1 = Point
            typealias _Payload2 = Extra
            let kind = JavaScriptValueKinds(of: value)
            if Int.decodableKinds.contains(kind) {
              do {
                let payload = try Int.decode(value, in: runtime)
                return ._Payload0(payload)
              } catch {
              }
            }
            if _Payload1.decodableKinds.contains(kind) {
              do {
                let payload = try _Payload1.decode(value, in: runtime)
                return .Point(payload)
              } catch {
              }
            }
            if JavaScriptValueKinds.object.contains(kind) {
              do {
                let payload = try JavaScriptValue.decodeTuple(value, as: _Payload1.self, _Payload1.self, in: runtime)
                return .segment(payload)
              } catch {
              }
            }
            if JavaScriptValueKinds.object.contains(kind) {
              do {
                let payload = try JavaScriptValue.decodeTuple(value, in: runtime, { value, runtime in
                    return try JavaScriptValue.decodeTuple(value, as: _Payload1.self, _Payload1.self, in: runtime)
                  }, { value, runtime in
                    return try _Payload1.decode(value, in: runtime)
                  })
                return .nested(payload)
              } catch {
              }
            }
            if _Payload2.decodableKinds.contains(kind) {
              do {
                let payload = try _Payload2.decode(value, in: runtime)
                return .extra(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shape", received: value.copied(in: runtime).kind.rawValue, expected: ["Int", "Point", "(Point, Point)", "((Point, Point), Point)", "Extra"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            typealias _Payload1 = Point
            typealias _Payload2 = Extra
            switch value {
            case ._Payload0(let payload):
              return try Int.encode(payload, in: runtime)
            case .Point(let payload):
              return try _Payload1.encode(payload, in: runtime)
            case .segment(let payload):
              return try JavaScriptValue.encoding(in: runtime) { slot in
                try JavaScriptValue.encodeTuple(payload, into: slot, in: runtime)
              }
            case .nested(let payload):
              return try JavaScriptValue.encoding(in: runtime) { slot in
                try JavaScriptValue.encodeTuple(payload, into: slot, in: runtime, { value, slot, runtime in
                    try JavaScriptValue.encodeTuple(value, into: slot, in: runtime)
                  }, { value, slot, runtime in
                    try _Payload1.encode(value, into: slot, in: runtime)
                  })
              }
            case .extra(let payload):
              return try _Payload2.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            typealias _Payload1 = Point
            typealias _Payload2 = Extra
            switch value {
            case ._Payload0(let payload):
              try Int.encode(payload, into: slot, in: runtime)
            case .Point(let payload):
              try _Payload1.encode(payload, into: slot, in: runtime)
            case .segment(let payload):
              try JavaScriptValue.encodeTuple(payload, into: slot, in: runtime)
            case .nested(let payload):
              try JavaScriptValue.encodeTuple(payload, into: slot, in: runtime, { value, slot, runtime in
                  try JavaScriptValue.encodeTuple(value, into: slot, in: runtime)
                }, { value, slot, runtime in
                  try _Payload1.encode(value, into: slot, in: runtime)
                })
            case .extra(let payload):
              try _Payload2.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: Int.Type) throws -> Int {
            if case ._Payload0(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shape", received: _payloadTypeName, expected: ["Int"]))
          }

          nonisolated public func `as`(_ type: Point.Type) throws -> Point {
            if case .Point(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shape", received: _payloadTypeName, expected: ["Point"]))
          }

          nonisolated public func `as`(_ type: (Point, Point).Type) throws -> (Point, Point) {
            if case .segment(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shape", received: _payloadTypeName, expected: ["(Point, Point)"]))
          }

          nonisolated public func `as`(_ type: ((Point, Point), Point).Type) throws -> ((Point, Point), Point) {
            if case .nested(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shape", received: _payloadTypeName, expected: ["((Point, Point), Point)"]))
          }

          nonisolated public func `as`(_ type: Extra.Type) throws -> Extra {
            if case .extra(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Shape", received: _payloadTypeName, expected: ["Extra"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case ._Payload0:
              return "Int"
            case .Point:
              return "Point"
            case .segment:
              return "(Point, Point)"
            case .nested:
              return "((Point, Point), Point)"
            case .extra:
              return "Extra"
            }
          }
        }

        extension Shape: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """
    )
  }

  @Test
  func `Double-optional after single-optional and backticked Double before Int32 warn`() {
    assertExpansion(
      """
      @Union
      enum Redundant {
        case single(String?)
        case nested(String??)
        case num(`Double`)
        case small(Int32)
      }
      """,
      expandedSource: """
        enum Redundant {
          case single(String?)
          case nested(String??)
          case num(`Double`)
          case small(Int32)

          private func _assertTypesConformance() {
            func num(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            num(`Double`.self)
            func small(_: (some JavaScriptDecodable & JavaScriptEncodable).Type) {
            }
            small(Int32.self)
          }

          nonisolated public static var decodableKinds: JavaScriptValueKinds {
            return [String?.decodableKinds, String??.decodableKinds, `Double`.decodableKinds, Int32.decodableKinds]
          }

          @JavaScriptActor
          public static func decode(_ value: borrowing JavaScriptBorrowedValue, in runtime: borrowing JavaScriptRuntime) throws -> Self {
            let kind = JavaScriptValueKinds(of: value)
            if String?.decodableKinds.contains(kind) {
              do {
                let payload = try String?.decode(value, in: runtime)
                return .single(payload)
              } catch {
              }
            }
            if String??.decodableKinds.contains(kind) {
              do {
                let payload = try String??.decode(value, in: runtime)
                return .nested(payload)
              } catch {
              }
            }
            if `Double`.decodableKinds.contains(kind) {
              do {
                let payload = try `Double`.decode(value, in: runtime)
                return .num(payload)
              } catch {
              }
            }
            if Int32.decodableKinds.contains(kind) {
              do {
                let payload = try Int32.decode(value, in: runtime)
                return .small(payload)
              } catch {
              }
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Redundant", received: value.copied(in: runtime).kind.rawValue, expected: ["String?", "String??", "`Double`", "Int32"]))
          }

          @JavaScriptActor
          public static func encode(_ value: Self, in runtime: borrowing JavaScriptRuntime) throws -> JavaScriptValue {
            switch value {
            case .single(let payload):
              return try String?.encode(payload, in: runtime)
            case .nested(let payload):
              return try String??.encode(payload, in: runtime)
            case .num(let payload):
              return try `Double`.encode(payload, in: runtime)
            case .small(let payload):
              return try Int32.encode(payload, in: runtime)
            }
          }

          @JavaScriptActor
          public static func encode(
            _ value: Self,
            into slot: borrowing JavaScriptValue.Slot,
            in runtime: borrowing JavaScriptRuntime
          ) throws {
            switch value {
            case .single(let payload):
              try String?.encode(payload, into: slot, in: runtime)
            case .nested(let payload):
              try String??.encode(payload, into: slot, in: runtime)
            case .num(let payload):
              try `Double`.encode(payload, into: slot, in: runtime)
            case .small(let payload):
              try Int32.encode(payload, into: slot, in: runtime)
            }
          }

          nonisolated public func `as`(_ type: String?.Type) throws -> String? {
            if case .single(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Redundant", received: _payloadTypeName, expected: ["String?"]))
          }

          nonisolated public func `as`(_ type: String??.Type) throws -> String?? {
            if case .nested(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Redundant", received: _payloadTypeName, expected: ["String??"]))
          }

          nonisolated public func `as`(_ type: `Double`.Type) throws -> `Double` {
            if case .num(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Redundant", received: _payloadTypeName, expected: ["`Double`"]))
          }

          nonisolated public func `as`(_ type: Int32.Type) throws -> Int32 {
            if case .small(let payload) = self {
              return payload
            }
            throw Exceptions.UnionCaseMismatch((unionName: "Redundant", received: _payloadTypeName, expected: ["Int32"]))
          }

          nonisolated private var _payloadTypeName: String {
            switch self {
            case .single:
              return "String?"
            case .nested:
              return "String??"
            case .num:
              return "`Double`"
            case .small:
              return "Int32"
            }
          }
        }

        extension Redundant: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@Union case 'nested' is never decoded: case 'single' is tried first, and 'String?' already decodes every value that 'String??' can decode. Move case 'nested' before case 'single'",
          line: 4,
          column: 8,
          severity: .warning,
          notes: [NoteSpec(message: "case 'single' is declared here", line: 3, column: 8)]
        ),
        DiagnosticSpec(
          message:
            "@Union case 'small' is never decoded: case 'num' is tried first, and 'Double' decodes every JavaScript number, and 'Int32' decodes only numbers. Move case 'small' before case 'num'",
          line: 6,
          column: 8,
          severity: .warning,
          notes: [NoteSpec(message: "case 'num' is declared here", line: 5, column: 8)]
        ),
      ]
    )
  }
}
