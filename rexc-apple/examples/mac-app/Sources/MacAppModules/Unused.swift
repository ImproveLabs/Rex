import RexcCore

/// A Rexc module that Rust's code never uses: the release link with dead stripping drops its vtable symbol
/// (`rexc_apple_Unused_vtable`).
@RexcModule
public final class Unused: UnusedSpec {
  public func ping() -> Int {
    1
  }
}
