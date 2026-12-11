import RexCore

/// A Rex module that Rust's code never uses: its generated binding is dead code, so the release
/// link with dead stripping drops its vtable symbol (`rex_apple_Unused_vtable`).
@RexModule
public final class Unused {
  @Rex func ping() -> Int {
    1
  }
}
