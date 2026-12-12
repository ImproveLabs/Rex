// spike/node-host: the Node half of `@RexModule` and `@RexRecord` (RexNodeMacros.swift). It is additive:
// with the Node half removed, an expansion is byte for byte the one without it, which the tests in
// RexMacrosTests.swift (unchanged, run against `RexModuleMacro` and `RexRecordMacro`) pin down.
import Foundation
import RexMacrosCore
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import Testing

/// The Rex macros of a build without expo-modules-core, as RexCore declares them on spike/node-host.
let rexNodeSpecs: [String: MacroSpec] = [
  "RexModule": MacroSpec(type: RexNodeModuleMacro.self, conformances: ["Sendable", "RexModule"]),
  "Rex": MacroSpec(type: RexMemberMacro.self),
  "Event": MacroSpec(type: RexEventMacro.self),
  "RexRecord": MacroSpec(type: RexNodeRecordMacro.self, conformances: ["RexEncodable", "RexDecodable", "Sendable", "RexNodeRepresentable"]),
]

/// Removes what the Node half adds: the `#if REX_NODE` definition after a module, and the
/// `RexNodeRepresentable` extension after a record.
func removingNodeHalf(_ source: String) -> String {
  let patterns = [
    #"\n+#if REX_NODE\n@_cdecl\("rex_node_[A-Za-z0-9_]+_definition"\)[\s\S]*?\n#endif"#,
    #"\n+extension [A-Za-z0-9_.]+: RexNodeRepresentable \{\n  #if REX_NODE[\s\S]*?\n  #endif\n\}"#,
  ]
  var result = source
  for pattern in patterns {
    result = result.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
  }
  return result
}

private let sources = [
  // RexMacrosTests' module without Expo.
  """
  @RexModule
  public final class Clipboard {
    @Rex func add(a: Int, b: Int) -> Int { a + b }
    @Rex func echo(_ text: String) -> String { text }
    @Rex func pick(delay: Int) async throws -> String { "" }
    @Rex var ready: Bool { true }
    @Event var changed: (ClipboardChange) -> Void
    #if canImport(ExpoModulesCore)
    @JS func describe(value: JavaScriptValue) -> String { "" }
    #endif
  }
  """,
  // Every kind of member, a renamed module, events with and without payloads, records, an error.
  """
  @RexRecord
  public struct Point {
    public var x: Double = 0
    public var y: Double
  }

  @RexRecord
  struct Shape {
    var name: String
    var corners: [Point]
    var label: String?
  }

  @RexModule("Geometry")
  public final class GeometryModule {
    @Rex func noop() {}
    @Rex func fail(code: String) throws {}
    @Rex func area(of shape: Shape, scale: Double?) -> Double { 0 }
    @Rex("move") func translate(_ point: Point, by offset: Point, _ times: Int? = nil) throws -> Point { point }
    @Rex func later(ms: Int) async {}
    @Rex func fetch(_ names: [String: [Point?]], _ tail: Set<String>?) async throws -> [Shape] { [] }
    @Rex var version: String { "1" }
    @Rex var failing: Int { get throws { 0 } }
    @Event var tick: (Point) -> Void
    @Event("ping") var onPing: () -> Void
    @MainActor @Rex func peek() -> Int { 0 }
    func plain() {}
  }
  """,
]

@Suite("The Node half")
struct RexNodeMacrosTests {
  @Test(arguments: sources.indices)
  func `adds to the expansion without @RexModule and @RexRecord's own changing`(index: Int) {
    let old = expand(sources[index], specs: rexOnlySpecs)
    let new = expand(sources[index], specs: rexNodeSpecs)
    #expect(new.source != old.source)
    #expect(removingNodeHalf(new.source) == old.source)
    #expect(new.diagnostics == old.diagnostics)
  }

  @Test
  func `one Node-API function per member, decoding each argument by its static type`() {
    let new = expand(sources[1], specs: rexNodeSpecs)
    let expected = #"""
      #if REX_NODE
      @_cdecl("rex_node_GeometryModule_definition")
      nonisolated public func _rexNode_GeometryModule() -> UnsafeRawPointer {
        RexNodeDefinition.of(GeometryModule.self) { module in
          RexNodeDefinition(
            name: GeometryModule._rexName,
            className: "GeometryModule",
            vtable: GeometryModule._rexVTable.pointer,
            dispatcher: module._rexEvents,
            events: [.payload("tick", (Point).self), .bare("ping")],
            members: [
              .function("noop", required: 0, parameters: 0) { a in
                module.noop()
                return a.undefined
              },
              .function("fail", required: 1, parameters: 1) { a in
                let a0 = try a.decode(0, "code", (String).self)
                try module.fail(code: a0)
                return a.undefined
              },
              .function("area", required: 1, parameters: 2) { a in
                let a0 = try a.decode(0, "shape", (Shape).self)
                let a1 = try a.decode(1, "scale", (Double?).self)
                return try a.encode(module.area(of: a0, scale: a1))
              },
              .function("move", required: 2, parameters: 3) { a in
                let a0 = try a.decode(0, "point", (Point).self)
                let a1 = try a.decode(1, "offset", (Point).self)
                let a2 = try a.decode(2, "times", (Int?).self)
                return try a.encode(try module.translate(a0, by: a1, a2))
              },
              .async("later", required: 1, parameters: 1) { a in
                let a0 = try a.decode(0, "ms", (Int).self)
                return {
                  await module.later(ms: a0)
                  return .undefined
                }
              },
              .async("fetch", required: 1, parameters: 2) { a in
                let a0 = try a.decode(0, "names", ([String: [Point?]]).self)
                let a1 = try a.decode(1, "tail", (Set<String>?).self)
                return {
                  let r = try await module.fetch(a0, a1)
                  return RexNodeValue(r)
                }
              },
              .getter("version") { a in
                try a.encode(module.version)
              },
              .getter("failing") { a in
                try a.encode(try module.failing)
              },
              .function("peek", required: 0, parameters: 0) { a in
                let _rexCaptured = _RexUnchecked((module))
                return try a.encode(try _rexOnMain("GeometryModule.peek") {
                    let (module) = _rexCaptured.value;
                    return module.peek()
                  })
              }
            ]
          )
        }
      }
      #endif
      """#
    #expect(new.source.contains(expected))
  }

  @Test
  func `a record reads and writes a plain object`() {
    let new = expand(sources[1], specs: rexNodeSpecs)
    let expected = #"""
      extension Point: RexNodeRepresentable {
        #if REX_NODE
        nonisolated public init(_rexNode object: RexNodeObject) throws(RexNodeError) {
          self.x = try object.field("x", (Double).self, hasDefault: true)
          self.y = try object.field("y", (Double).self, hasDefault: false)
        }
        nonisolated public static func _rexNodeDecode(_ value: OpaquePointer, _ env: OpaquePointer) throws(RexNodeError) -> Self {
          try Self(_rexNode: RexNodeObject(value, env, record: "Point"))
        }
        nonisolated public func _rexNodeEncode(_ env: OpaquePointer) throws(RexNodeError) -> OpaquePointer {
          let object = try RexNodeObject(env, record: "Point")
          try object.set("x", self.x)
          try object.set("y", self.y)
          return object.value
        }
        #endif
      }
      """#
    #expect(new.source.contains(expected))
  }

  @Test
  func `a nested module gets no Node half, as it gets no vtable symbol`() {
    let source = """
      enum Outer {
        @RexModule
        final class Inner {
          @Rex func add(a: Int, b: Int) -> Int { a + b }
        }
      }
      """
    let old = expand(source, specs: rexOnlySpecs)
    let new = expand(source, specs: rexNodeSpecs)
    #expect(new == old)
  }

  @Test
  func `a member passing a SharedRef says it can't run on Node, and an event carrying one is left out`() {
    let new = expand(
      """
      @RexModule
      public final class Store {
        @Rex func make() -> SharedRef<Item> { SharedRef(Item()) }
        @Event var onItem: (SharedRef<Item>) -> Void
        @Event var changed: () -> Void
      }
      """,
      specs: rexNodeSpecs
    )
    #expect(new.diagnostics.isEmpty, "\(new.diagnostics)")
    #expect(new.source.contains("'make' takes or returns a closure, a RexBuffer or a SharedRef"), "\(new.source)")
    #expect(new.source.contains("events: [.bare(\"changed\")]"), "\(new.source)")
  }
}
