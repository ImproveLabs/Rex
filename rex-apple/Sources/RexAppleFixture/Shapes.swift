import Foundation
import RexCore
#if REX_NODE
import RexNodeAPI
#endif

@RexRecord
nonisolated public struct Point {
  var x: Double = 0
  var y: Double = 0
}

/// A union of every kind of case: a tag, one value (unlabeled and labeled), and two labeled values that cross as the
/// fields of a record named after the case (`Segment`).
@RexUnion
nonisolated public enum Shape {
  case empty
  case circle(radius: Double)
  case dot(Point)
  case segment(from: Point, to: Point)
  case polygon([Point])
  case nested(Length)
}

/// A union whose every case carries one value: with expo-modules-core it is also Expo's `@Union`, so JavaScript can
/// pass it.
@RexUnion
nonisolated public enum Length {
  case points(Double)
  case named(String)
}

/// Rust passes and gets unions in every position: argument, result, array, optional, closure, event and async result.
@RexModule
public final class Shapes {
  @Rex func describe(_ shape: Shape) -> String {
    switch shape {
    case .empty: "empty"
    case .circle(let radius): "circle \(radius)"
    case .dot(let point): "dot \(point.x),\(point.y)"
    case .segment(let from, let to): "segment \(from.x),\(from.y) \(to.x),\(to.y)"
    case .polygon(let points): "polygon of \(points.count)"
    case .nested(.points(let points)): "nested \(points)pt"
    case .nested(.named(let name)): "nested \(name)"
    }
  }

  @Rex func roundTrip(_ shape: Shape) -> Shape {
    shape
  }

  @Rex func all(_ shapes: [Shape]) -> [Shape] {
    shapes
  }

  @Rex func first(of shapes: [Shape]) -> Shape? {
    shapes.first
  }

  @Rex func transform(_ shape: Shape, with change: (Shape) throws -> Shape) throws -> Shape {
    try change(shape)
  }

  @Rex func later(_ shape: Shape) async -> Shape {
    shape
  }

  @Rex func announce(_ shape: Shape) {
    drawn(shape)
  }

  @Event var drawn: (Shape) -> Void
}
