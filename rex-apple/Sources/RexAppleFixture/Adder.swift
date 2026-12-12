import RexCore

/// The module `rust/rex-counter` declares and calls with one call site on both platforms: Kotlin's `AdderModule`
/// (android/rex-test) implements the same declaration, so `Adder::add` is the same Rust function on Apple and Android
/// targets.
@RexModule
public final class Adder: AdderSpec {
  public func add(a: Int32, b: Int32) -> Int32 {
    a &+ b
  }
}
