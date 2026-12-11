import Foundation
import SwiftParser
import SwiftSyntax
import Testing

@testable import ExpoModulesCLI

/// Parses a Swift type spelling into a `TypeNode`, the way the surface visitor does for a boundary
/// type. Wraps the spelling in a throwaway declaration so the parser yields a `TypeSyntax`.
private func node(_ spelling: String) -> TypeNode {
  let tree = Parser.parse(source: "let _: \(spelling)")
  guard let varDecl = tree.statements.first?.item.as(VariableDeclSyntax.self),
    let type = varDecl.bindings.first?.typeAnnotation?.type
  else {
    return .unknown(text: spelling)
  }
  return typeNode(from: type)
}

@Suite("Type node parsing")
struct TypeNodeTests {
  @Test
  func `Maps the JS primitives`() {
    #expect(node("Int") == .primitive(name: "Int", jsType: .number))
    #expect(node("Double") == .primitive(name: "Double", jsType: .number))
    #expect(node("String") == .primitive(name: "String", jsType: .string))
    #expect(node("Bool") == .primitive(name: "Bool", jsType: .boolean))
  }

  @Test
  func `Maps the numeric types that cross as a JS number`() {
    for name in ["Int8", "Int16", "Int32", "UInt", "UInt8", "UInt16", "UInt32", "Float", "CGFloat"] {
      #expect(node(name) == .primitive(name: name, jsType: .number))
    }
  }

  @Test
  func `Maps the 64-bit fixed-width integers to a JS bigint`() {
    #expect(node("Int64") == .primitive(name: "Int64", jsType: .bigint))
    #expect(node("UInt64") == .primitive(name: "UInt64", jsType: .bigint))
  }

  @Test
  func `A non-primitive nominal type is a ref`() {
    #expect(node("Point") == .ref(name: "Point"))
    // A qualified name keeps its full spelling.
    #expect(node("Foo.Bar") == .ref(name: "Foo.Bar"))
  }

  @Test
  func `Optionals: sugar, IUO, and the explicit generic all collapse to .optional`() {
    #expect(node("Point?") == .optional(wrapped: .ref(name: "Point")))
    #expect(node("Int!") == .optional(wrapped: .primitive(name: "Int", jsType: .number)))
    #expect(node("Optional<String>") == .optional(wrapped: .primitive(name: "String", jsType: .string)))
  }

  @Test
  func `Arrays: sugar and the explicit generic`() {
    #expect(node("[String]") == .array(element: .primitive(name: "String", jsType: .string)))
    #expect(node("Array<Point>") == .array(element: .ref(name: "Point")))
  }

  @Test
  func `Dictionaries: sugar and the explicit generic`() {
    #expect(
      node("[String: Int]")
        == .dictionary(
          key: .primitive(name: "String", jsType: .string),
          value: .primitive(name: "Int", jsType: .number)
        )
    )
    #expect(
      node("Dictionary<String, Point>")
        == .dictionary(key: .primitive(name: "String", jsType: .string), value: .ref(name: "Point"))
    )
  }

  @Test
  func `Promise wraps its value`() {
    #expect(node("Promise<Int>") == .promise(value: .primitive(name: "Int", jsType: .number)))
    #expect(node("Promise<[Point]>") == .promise(value: .array(element: .ref(name: "Point"))))
  }

  @Test
  func `SharedRef holds its native type`() {
    #expect(node("SharedRef<UIImage>") == .sharedRef(native: .ref(name: "UIImage")))
    #expect(node("SharedRef<String>") == .sharedRef(native: .primitive(name: "String", jsType: .string)))
    // Core's module qualifier names the same type.
    #expect(node("ExpoModulesCore.SharedRef<Data>") == .sharedRef(native: .ref(name: "Data")))
    // A `SharedRef` from any other module is not core's, so it stays a ref.
    #expect(node("Other.SharedRef<Data>") == .ref(name: "Other.SharedRef<Data>"))
    #expect(
      node("[SharedRef<UIImage>]?")
        == .optional(wrapped: .array(element: .sharedRef(native: .ref(name: "UIImage"))))
    )
  }

  @Test
  func `SharedRef encodes its kind and native type`() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let json = String(decoding: try encoder.encode(node("SharedRef<UIImage>")), as: UTF8.self)
    #expect(
      json == #"{"kind":"sharedRef","native":{"kind":"ref","name":"UIImage","typeof":"object"},"typeof":"object"}"#
    )
  }

  @Test
  func `Closures: parameters and a Void result collapsed to nil`() {
    #expect(
      node("(String) -> Void")
        == .function(
          parameters: [.primitive(name: "String", jsType: .string)],
          returns: nil,
          isAsync: false,
          isThrowing: false
        )
    )
    #expect(
      node("(Int, Point) -> String")
        == .function(
          parameters: [.primitive(name: "Int", jsType: .number), .ref(name: "Point")],
          returns: .primitive(name: "String", jsType: .string),
          isAsync: false,
          isThrowing: false
        )
    )
  }

  @Test
  func `Closure async and throws effects are captured`() {
    #expect(
      node("() async -> Int")
        == .function(
          parameters: [],
          returns: .primitive(name: "Int", jsType: .number),
          isAsync: true,
          isThrowing: false
        )
    )
    #expect(
      node("() throws -> Int")
        == .function(
          parameters: [],
          returns: .primitive(name: "Int", jsType: .number),
          isAsync: false,
          isThrowing: true
        )
    )
    #expect(
      node("() async throws -> Void")
        == .function(parameters: [], returns: nil, isAsync: true, isThrowing: true)
    )
  }

  @Test
  func `An @escaping attribute is stripped to the underlying type`() {
    #expect(
      node("@escaping (Int) -> Void")
        == .function(
          parameters: [.primitive(name: "Int", jsType: .number)],
          returns: nil,
          isAsync: false,
          isThrowing: false
        )
    )
  }

  @Test
  func `Single-element parentheses are peeled, so an optional closure parses`() {
    #expect(node("(Int)") == .primitive(name: "Int", jsType: .number))
    #expect(
      node("((Int) -> Void)?")
        == .optional(
          wrapped: .function(
            parameters: [.primitive(name: "Int", jsType: .number)],
            returns: nil,
            isAsync: false,
            isThrowing: false
          )
        )
    )
  }

  @Test
  func `Composed types nest`() {
    // `[Point]?`, an optional array of refs.
    #expect(node("[Point]?") == .optional(wrapped: .array(element: .ref(name: "Point"))))
    // A dictionary whose value is an array of optionals.
    #expect(
      node("[String: [Int?]]")
        == .dictionary(
          key: .primitive(name: "String", jsType: .string),
          value: .array(element: .optional(wrapped: .primitive(name: "Int", jsType: .number)))
        )
    )
  }

  @Test
  func `An unmodeled generic keeps its name and arguments as a ref`() {
    #expect(node("Set<Int>") == .ref(name: "Set<Int>"))
    #expect(node("Either<String, Point>") == .ref(name: "Either<String, Point>"))
  }

  @Test
  func `An unmodeled spelling is preserved as .unknown`() {
    // A bare identifier is syntactically indistinguishable from a nominal type, so a generic
    // parameter `T` reads as a ref, the generator resolves (or flags) it.
    #expect(node("T") == .ref(name: "T"))
    // A tuple the macros don't convert keeps its verbatim text as .unknown rather than being dropped.
    #expect(node("(x: Int, Bool)") == .unknown(text: "(x: Int, Bool)"))
  }

  @Test
  func `An unlabeled tuple is a tuple and a labeled one an object`() {
    #expect(
      node("(Int, [Point])")
        == .tuple(elements: [.primitive(name: "Int", jsType: .number), .array(element: .ref(name: "Point"))])
    )
    #expect(
      node("(x: Double, y: Double)?")
        == .optional(
          wrapped: .object(properties: [
            TypeNodeProperty(name: "x", type: .primitive(name: "Double", jsType: .number)),
            TypeNodeProperty(name: "y", type: .primitive(name: "Double", jsType: .number)),
          ])
        )
    )
    #expect(node("(Int, Int)").jsType == .object)
    #expect(node("(x: Int, y: Int)").jsType == .object)
  }

  @Test
  func `Tuple and object nodes encode their elements and properties`() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let tuple = String(decoding: try encoder.encode(node("(Int, String)")), as: UTF8.self)
    #expect(
      tuple
        == #"{"elements":[{"kind":"primitive","name":"Int","typeof":"number"},{"kind":"primitive","name":"String","typeof":"string"}],"kind":"tuple","typeof":"object"}"#
    )
    let object = String(decoding: try encoder.encode(node("(x: Int, y: Int)")), as: UTF8.self)
    #expect(
      object
        == #"{"kind":"object","properties":[{"name":"x","type":{"kind":"primitive","name":"Int","typeof":"number"}},{"name":"y","type":{"kind":"primitive","name":"Int","typeof":"number"}}],"typeof":"object"}"#
    )
    let named = TypeNode.tuple(elements: [.primitive(name: "Int", jsType: .number)], name: "MyModule.Pair")
    #expect(
      String(decoding: try encoder.encode(named), as: UTF8.self)
        == #"{"elements":[{"kind":"primitive","name":"Int","typeof":"number"}],"kind":"tuple","name":"MyModule.Pair","typeof":"object"}"#
    )
  }

  @Test
  func `Every node reports its typeof category`() {
    // Primitives map to their JS primitive.
    #expect(node("Int").jsType == .number)
    #expect(node("Double").jsType == .number)
    #expect(node("String").jsType == .string)
    #expect(node("Bool").jsType == .boolean)
    // Every structured object kind is `object`.
    #expect(node("[String]").jsType == .object)
    #expect(node("[String: Int]").jsType == .object)
    #expect(node("Promise<Int>").jsType == .object)
    #expect(node("Point").jsType == .object)
    #expect(node("SharedRef<String>").jsType == .object)
    // A closure is `function`.
    #expect(node("(Int) -> Void").jsType == .function)
    // An optional reports the category of its present value, not `undefined` (the absent case is
    // carried structurally by the wrapper).
    #expect(node("Int?").jsType == .number)
    #expect(node("Point?").jsType == .object)
    // An unmodeled spelling has no known category.
    #expect(node("(x: Int, Bool)").jsType == nil)
  }

  @Test
  func `Recognizes Swift-qualified standard types and CoreGraphics.CGFloat`() {
    #expect(node("Swift.String") == .primitive(name: "String", jsType: .string))
    #expect(node("Swift.Int64") == .primitive(name: "Int64", jsType: .bigint))
    #expect(node("CoreGraphics.CGFloat") == .primitive(name: "CGFloat", jsType: .number))
    #expect(node("Swift.CGFloat") == .ref(name: "Swift.CGFloat"))
    #expect(node("Swift.Optional<String>") == .optional(wrapped: .primitive(name: "String", jsType: .string)))
    #expect(node("Swift.Array<Int>") == .array(element: .primitive(name: "Int", jsType: .number)))
    #expect(
      node("Swift.Dictionary<Swift.String, Point>")
        == .dictionary(key: .primitive(name: "String", jsType: .string), value: .ref(name: "Point"))
    )
    #expect(
      node("() -> Swift.Void")
        == .function(parameters: [], returns: nil, isAsync: false, isThrowing: false)
    )
    #expect(
      node("() -> (Void)")
        == .function(parameters: [], returns: nil, isAsync: false, isThrowing: false)
    )
  }

  @Test
  func `Strips backticks from labeled tuple element names`() {
    #expect(
      node("(`default`: Int, `class`: String)")
        == .object(properties: [
          TypeNodeProperty(name: "default", type: .primitive(name: "Int", jsType: .number)),
          TypeNodeProperty(name: "class", type: .primitive(name: "String", jsType: .string)),
        ])
    )
  }

  @Test
  func `Treats wildcard tuple labels as unlabeled and typed throws(Never) as non-throwing`() {
    #expect(node("(_: Int)") == .primitive(name: "Int", jsType: .number))
    #expect(
      node("(_: Int, _: String)")
        == .tuple(elements: [
          .primitive(name: "Int", jsType: .number),
          .primitive(name: "String", jsType: .string),
        ])
    )
    #expect(
      node("() throws(Never) -> (_: Void)")
        == .function(parameters: [], returns: nil, isAsync: false, isThrowing: false)
    )
    #expect(
      node("() throws((Swift.Never)) -> Int")
        == .function(
          parameters: [],
          returns: .primitive(name: "Int", jsType: .number),
          isAsync: false,
          isThrowing: false
        )
    )
  }
}
