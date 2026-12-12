// The Node half of `@RexSpec` and `@RexRecord` (RexNodeMacros.swift): what a build without expo-modules-core adds
// under `#if REX_NODE` so that Bun and Node call the module through Node-API.
import Foundation
import RexMacrosCore
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import Testing

/// The Rex macros of a build without expo-modules-core, with records' Node half.
let rexNodeSpecs: [String: MacroSpec] = rexOnlySpecs.merging(
  ["RexRecord": MacroSpec(type: RexNodeRecordMacro.self, conformances: ["RexEncodable", "RexDecodable", "Sendable", "RexNodeRepresentable"])],
  uniquingKeysWith: { $1 }
)

/// Every kind of member, events with and without payloads, a Rust-only member and a setter.
private let geometrySpec = """
  @RexSpec(
    name: "Geometry",
    implementation: GeometryModule.self,
    fingerprints: ["noop": "0000000000000001", "fail": "0000000000000002", "area": "0000000000000003", "move": "0000000000000004", "later": "0000000000000005", "fetch": "0000000000000006", "version": "0000000000000007", "scale": "0000000000000008", "set:scale": "0000000000000008", "peek": "0000000000000009", "secret": "000000000000000a", "tick": "000000000000000b", "ping": "000000000000000c"],
    events: ["tick", "ping"],
    observed: [],
    rustOnly: ["secret"]
  )
  nonisolated public protocol GeometrySpec: RexModuleSpec {
    func noop() throws
    func fail(code: String) throws
    func area(shape: Shape, scale: Double?) throws -> Double
    func move(point: Point, offset: Point, times: Int?) throws -> Point
    func later(ms: Int) async throws
    func fetch(names: [String: [Point?]], tail: [String]?) async throws -> [Shape]
    var version: String { get }
    var scale: Double { get set }
    @MainActor func peek() throws -> Int
    func secret() throws -> Int
    func tick(_ payload: Point)
    func ping()
  }
  """

@Suite("The Node half")
struct RexNodeMacrosTests {
  @Test
  func `one Node-API function per member JavaScript calls, decoding each argument by its static type`() {
    let new = expand(geometrySpec, specs: rexNodeSpecs)
    #expect(new.diagnostics.isEmpty, "\(new.diagnostics)")
    let expected = #"""
      #if REX_NODE
      @_cdecl("rex_node_GeometryModule_definition")
      nonisolated public func _rexNode_GeometrySpec() -> UnsafeRawPointer {
        RexNodeDefinition.of(GeometryModule.self) { module in
          RexNodeDefinition(
            name: GeometryModule._rexName,
            className: "GeometryModule",
            vtable: GeometryModule._rexVTable,
            dispatcher: module._rexEvents,
            events: [.payload("tick", (Point).self), .bare("ping")],
            members: [
              .function("noop", required: 0, parameters: 0) { a in
                try _rexSpec_GeometrySpec.m0(module)
                return a.undefined
              },
              .function("fail", required: 1, parameters: 1) { a in
                let a0 = try a.decode(0, "code", (String).self)
                try _rexSpec_GeometrySpec.m1(module, a0)
                return a.undefined
              },
              .function("area", required: 1, parameters: 2) { a in
                let a0 = try a.decode(0, "shape", (Shape).self)
                let a1 = try a.decode(1, "scale", (Double?).self)
                return try a.encode(try _rexSpec_GeometrySpec.m2(module, a0, a1))
              },
              .function("move", required: 2, parameters: 3) { a in
                let a0 = try a.decode(0, "point", (Point).self)
                let a1 = try a.decode(1, "offset", (Point).self)
                let a2 = try a.decode(2, "times", (Int?).self)
                return try a.encode(try _rexSpec_GeometrySpec.m3(module, a0, a1, a2))
              },
              .async("later", required: 1, parameters: 1) { a in
                let a0 = try a.decode(0, "ms", (Int).self)
                return {
                  try await _rexSpec_GeometrySpec.m4(module, a0)
                  return .undefined
                }
              },
      """#
    #expect(new.source.contains(expected), "\(new.source)")
    #expect(new.source.contains(#".getter("version") { a in"#), "\(new.source)")
    #expect(new.source.contains(#"_rexOnMain("GeometryModule.peek")"#), "\(new.source)")
    // Rust-only members have no Node half; a property has its getter only.
    let node = new.source.components(separatedBy: "#if REX_NODE").dropFirst().joined()
    #expect(!node.contains(#""secret""#), "\(new.source)")
    #expect(node.contains(#".getter("scale")"#), "\(new.source)")
    #expect(!node.contains("set:scale"), "\(new.source)")
  }

  @Test
  func `a record reads and writes a plain object`() {
    let new = expand(
      """
      @RexRecord
      public struct Point {
        public var x: Double = 0
        public var `extension`: Double
      }
      """,
      specs: rexNodeSpecs
    )
    let expected = #"""
      extension Point: RexNodeRepresentable {
        #if REX_NODE
        nonisolated public init(_rexNode object: RexNodeObject) throws(RexNodeError) {
          self.x = try object.field("x", (Double).self, hasDefault: true)
          self.`extension` = try object.field("extension", (Double).self, hasDefault: false)
        }
        nonisolated public static func _rexNodeDecode(_ value: OpaquePointer, _ env: OpaquePointer) throws(RexNodeError) -> Self {
          try Self(_rexNode: RexNodeObject(value, env, record: "Point"))
        }
        nonisolated public func _rexNodeEncode(_ env: OpaquePointer) throws(RexNodeError) -> OpaquePointer {
          let object = try RexNodeObject(env, record: "Point")
          try object.set("x", self.x)
          try object.set("extension", self.`extension`)
          return object.value
        }
        #endif
      }
      """#
    #expect(new.source.contains(expected))
  }

  @Test
  func `a member passing a SharedRef says it can't run on Node, and an event carrying one is left out`() {
    let new = expand(
      """
      @RexSpec(name: "Store", implementation: Store.self, fingerprints: ["make": "0000000000000001", "item": "0000000000000002", "changed": "0000000000000003"], events: ["item", "changed"], observed: [], rustOnly: [])
      public protocol StoreSpec: RexModuleSpec {
        func make() throws -> SharedRef<Item>
        func item(_ payload: SharedRef<Item>)
        func changed()
      }
      """,
      specs: rexNodeSpecs
    )
    #expect(new.diagnostics.isEmpty, "\(new.diagnostics)")
    #expect(new.source.contains("'make' takes or returns a closure, a RexBuffer or a SharedRef"), "\(new.source)")
    #expect(new.source.contains("events: [.bare(\"changed\")]"), "\(new.source)")
  }
}
