import RexCore

/// A Rex module that Rust's code never uses: the release link with dead stripping drops its vtable symbol
/// (`rex_apple_Unused_vtable`).
@RexModule
public final class Unused: UnusedSpec {
  public func ping() -> Int {
    1
  }
}
