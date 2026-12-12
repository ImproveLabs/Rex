import ExpoModulesCore
import RexCore

/// A Rex module that JavaScript uses and the Rust library doesn't: its vtable symbol has no reference, so dead
/// stripping drops it.
@RexModule
public final class Unbound: UnboundSpec {
  public func triple(value: Int) -> Int {
    value * 3
  }
}
