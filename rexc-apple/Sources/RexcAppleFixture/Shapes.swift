import Foundation
import RexcCore
#if REXC_NODE
import RexcNodeAPI
#endif

/// Rust passes and gets unions in every position: argument, result, array, optional, closure, event and async result.
@RexcModule
public final class Shapes: ShapesSpec {
  public func describe(shape: Shape) -> String {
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

  public func roundTrip(shape: Shape) -> Shape {
    shape
  }

  public func all(shapes: [Shape]) -> [Shape] {
    shapes
  }

  public func first(shapes: [Shape]) -> Shape? {
    shapes.first
  }

  public func transform(shape: Shape, change: @escaping @Sendable (Shape) throws -> Shape) throws -> Shape {
    try change(shape)
  }

  public func later(shape: Shape) async -> Shape {
    shape
  }

  public func announce(shape: Shape) {
    drawn(shape)
  }
}
