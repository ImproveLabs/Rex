import ExpoModulesCore
import RexCore

/// A Rex module that JavaScript uses and the Rust library doesn't (its build script scans only the
/// files at the top of `module/ios`). Its vtable symbol has no reference, so dead stripping drops it.
@RexModule
public final class Unbound {
  @Rex func triple(_ value: Int) -> Int {
    value * 3
  }
}
