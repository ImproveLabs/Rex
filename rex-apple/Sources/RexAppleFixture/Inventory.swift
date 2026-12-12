import Foundation
import RexCore
#if REX_NODE
import RexNodeAPI
#endif
import Synchronization

/// The module of `rust/rex-apple-fixture/tests/rust_types.rs`: it passes types that Rust declares
/// (`InventoryTypes.swift`, generated from `rust/rex-apple-fixture/src/inventory_types.rs`).
@RexModule
public final class Inventory {
  nonisolated private struct State: Sendable {
    var items: [Item] = []
    var last: Change? = nil
    var reviews: [Review] = []
  }

  private let state = Mutex(State())

  @Rex func apply(_ change: Change) -> Stock {
    let stock = state.withLock { state -> Stock in
      switch change {
      case .added(let item):
        state.items.append(item)
      case .removed(let id):
        state.items.removeAll { $0.id == id }
      case .moved(let id, let to):
        if let index = state.items.firstIndex(where: { $0.id == id }) {
          state.items[index].location = to
        }
      case .reviewed(let review):
        state.reviews.append(review)
      case .rated(_, let review):
        state.reviews.append(review)
      case .cleared:
        state.items.removeAll()
        state.reviews.removeAll()
      }
      state.last = change
      return Self.stock(of: state)
    }
    changed(change)
    return stock
  }

  @Rex func condition(of id: Int) -> Condition? {
    state.withLock { state in state.items.first { $0.id == id }?.condition }
  }

  @Rex func echo(_ stock: Stock) -> Stock {
    stock
  }

  @Event var changed: (Change) -> Void

  private static func stock(of state: State) -> Stock {
    var byAisle: [String: [Int]] = [:]
    for item in state.items {
      if let aisle = item.location?.aisle {
        byAisle[aisle, default: []].append(item.id)
      }
    }
    let weight = state.items.reduce(0.0) { $0 + Double($1.quantity) * 0.5 }
    return Stock(items: state.items, byAisle: byAisle, lastChange: state.last, weightKg: weight, reviews: state.reviews)
  }
}
