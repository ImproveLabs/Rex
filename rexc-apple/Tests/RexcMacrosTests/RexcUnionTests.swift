import ExpoModulesMacrosCore
import Foundation
import RexcMacrosCore
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing

@Suite("@RexcUnion")
struct RexcUnionTests {
  @Test
  func `A union whose cases carry one value each is Expo's @Union plus the binary encoding`() {
    let source = """
      @RexcUnion
      public enum Size {
        case points(Double)
        case named(String)
      }
      """
    let rexc = expand(source, specs: rexcExpoSpecs)
    let expo = expand(source.replacingOccurrences(of: "@RexcUnion", with: "@Union"), specs: expoSpecs)
    #expect(rexc.diagnostics.isEmpty && expo.diagnostics.isEmpty, "\(rexc.diagnostics) \(expo.diagnostics)")
    #expect(rexc.source.contains("extension Size: nonisolated RexcEncodable, nonisolated RexcDecodable, Sendable {"))
    #expect(removingRexcHalf(rexc.source) == normalized(expo.source))
  }

  @Test(arguments: [rexcExpoSpecs, rexcOnlySpecs])
  func `Each case crosses as its index, then its values`(specs: [String: MacroSpec]) {
    let rexc = expand(
      """
      @RexcUnion
      public enum Shape {
        case empty
        case circle(radius: Double)
        case segment(from: Point, to: Point)
      }
      """,
      specs: specs
    )
    #expect(rexc.diagnostics.isEmpty, "\(rexc.diagnostics)")
    let expected = [
      "case .empty:\n      writer.writeFixed(Int32(0))",
      "case .circle(let v0):\n      writer.writeFixed(Int32(1))\n      v0.rexcEncode(into: &writer)",
      "case .segment(let v0, let v1):\n      writer.writeFixed(Int32(2))\n      v0.rexcEncode(into: &writer)\n      v1.rexcEncode(into: &writer)",
      "case 0:\n      self = .empty",
      "case 1:\n      self = .circle(radius: try _rexcDecode(&reader))",
      "case 2:\n      self = .segment(from: try _rexcDecode(&reader), to: try _rexcDecode(&reader))",
      #"throw RexcDecodeError.invalid("\(other) is not a case index of Shape")"#,
    ]
    for text in expected {
      #expect(rexc.source.contains(text), "\(text)\n---\n\(rexc.source)")
    }
  }

  @Test
  func `With Expo, a union that Expo's @Union doesn't take builds and refuses JavaScript`() {
    let rexc = expand(
      """
      @RexcUnion
      public enum Shape {
        case empty
        case circle(Double)
      }
      """,
      specs: rexcExpoSpecs
    )
    #expect(rexc.diagnostics.isEmpty, "\(rexc.diagnostics)")
    #expect(rexc.source.contains("extension Shape: nonisolated JavaScriptDecodable, nonisolated JavaScriptEncodable {"))
    #expect(rexc.source.components(separatedBy: #"code: "ERR_REXC_NOT_IN_JAVASCRIPT""#).count == 3, "\(rexc.source)")
  }

  @Test(arguments: [rexcExpoSpecs, rexcOnlySpecs])
  func `What can't cross is an error naming the case`(specs: [String: MacroSpec]) {
    let rexc = expand(
      """
      @RexcUnion
      public enum Bad {
        case pair(Int, Int)
        case callback(() -> Void)
        case object(SharedRef<Item>)
      }
      """,
      specs: specs
    )
    #expect(rexc.diagnostics.contains { $0.contains("@RexcUnion case 'pair' carries 2 values without a label on each") }, "\(rexc.diagnostics)")
    #expect(rexc.diagnostics.contains { $0.contains("@RexcUnion case 'callback' can't carry a closure") }, "\(rexc.diagnostics)")
    #expect(rexc.diagnostics.contains { $0.contains("@RexcUnion case 'object' can't carry a SharedRef") }, "\(rexc.diagnostics)")
    // No conformance piles "does not conform" on top of the errors.
    #expect(!rexc.source.contains("RexcEncodable"))
  }
}
