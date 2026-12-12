import ExpoModulesMacrosCore
import Foundation
import RexMacrosCore
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing

@Suite("@RexUnion")
struct RexUnionTests {
  @Test
  func `A union whose cases carry one value each is Expo's @Union plus the binary encoding`() {
    let source = """
      @RexUnion
      public enum Size {
        case points(Double)
        case named(String)
      }
      """
    let rex = expand(source, specs: rexExpoSpecs)
    let expo = expand(source.replacingOccurrences(of: "@RexUnion", with: "@Union"), specs: expoSpecs)
    #expect(rex.diagnostics.isEmpty && expo.diagnostics.isEmpty, "\(rex.diagnostics) \(expo.diagnostics)")
    #expect(rex.source.contains("extension Size: nonisolated RexEncodable, nonisolated RexDecodable, Sendable {"))
    #expect(removingRexHalf(rex.source) == normalized(expo.source))
  }

  @Test(arguments: [rexExpoSpecs, rexOnlySpecs])
  func `Each case crosses as its index, then its values`(specs: [String: MacroSpec]) {
    let rex = expand(
      """
      @RexUnion
      public enum Shape {
        case empty
        case circle(radius: Double)
        case segment(from: Point, to: Point)
      }
      """,
      specs: specs
    )
    #expect(rex.diagnostics.isEmpty, "\(rex.diagnostics)")
    let expected = [
      #"["union Shape{empty|circle:Double|segment(from:Point,to:Point)}"] + _rexLayoutOf((Double).self) + _rexLayoutOf((Point).self) + _rexLayoutOf((Point).self)"#,
      "case .empty:\n      writer.writeFixed(Int32(0))",
      "case .circle(let v0):\n      writer.writeFixed(Int32(1))\n      v0.rexEncode(into: &writer)",
      "case .segment(let v0, let v1):\n      writer.writeFixed(Int32(2))\n      v0.rexEncode(into: &writer)\n      v1.rexEncode(into: &writer)",
      "case 0:\n      self = .empty",
      "case 1:\n      self = .circle(radius: try _rexDecode(&reader))",
      "case 2:\n      self = .segment(from: try _rexDecode(&reader), to: try _rexDecode(&reader))",
      #"throw RexDecodeError.invalid("\(other) is not a case index of Shape")"#,
    ]
    for text in expected {
      #expect(rex.source.contains(text), "\(text)\n---\n\(rex.source)")
    }
  }

  @Test
  func `With Expo, a union that Expo's @Union doesn't take builds and refuses JavaScript`() {
    let rex = expand(
      """
      @RexUnion
      public enum Shape {
        case empty
        case circle(Double)
      }
      """,
      specs: rexExpoSpecs
    )
    #expect(rex.diagnostics.isEmpty, "\(rex.diagnostics)")
    #expect(rex.source.contains("extension Shape: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {"))
    #expect(rex.source.components(separatedBy: #"code: "ERR_REX_NOT_IN_JAVASCRIPT""#).count == 3, "\(rex.source)")
  }

  @Test(arguments: [rexExpoSpecs, rexOnlySpecs])
  func `What can't cross is an error naming the case`(specs: [String: MacroSpec]) {
    let rex = expand(
      """
      @RexUnion
      public enum Bad {
        case pair(Int, Int)
        case callback(() -> Void)
        case object(SharedRef<Item>)
      }
      """,
      specs: specs
    )
    #expect(rex.diagnostics.contains { $0.contains("@RexUnion case 'pair' carries 2 values without a label on each") }, "\(rex.diagnostics)")
    #expect(rex.diagnostics.contains { $0.contains("@RexUnion case 'callback' can't carry a closure") }, "\(rex.diagnostics)")
    #expect(rex.diagnostics.contains { $0.contains("@RexUnion case 'object' can't carry a SharedRef") }, "\(rex.diagnostics)")
    // No conformance piles "does not conform" on top of the errors.
    #expect(!rex.source.contains("RexEncodable"))
  }

  @Test
  func `The scanner's layout is the macro's`() throws {
    let model = RexUnionModel(
      name: "Shape",
      cases: [
        .init(name: "empty", values: []),
        .init(name: "circle", values: [.init(label: "radius", type: "Double")]),
        .init(name: "segment", values: [.init(label: "from", type: "Point"), .init(label: "to", type: "Point")]),
      ]
    )
    #expect(layout(of: model) == "union Shape{empty|circle:Double|segment(from:Point,to:Point)}")
    #expect(model.cases.map(\.recordName) == [nil, nil, "Segment"])
  }
}
