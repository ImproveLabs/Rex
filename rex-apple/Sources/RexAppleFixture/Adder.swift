import RexCore
#if REX_NODE
import RexNodeAPI
#endif

/// The module `rust/rex-counter` calls with one call site on both platforms: Kotlin's `AdderModule`
/// (android/rex-test) declares the same member, so the generated `Adder::add` is the same Rust function on
/// Apple and Android targets.
@RexModule
public final class Adder {
  @Rex func add(a: Int32, b: Int32) -> Int32 {
    a &+ b
  }
}
