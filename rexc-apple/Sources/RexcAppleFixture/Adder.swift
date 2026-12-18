import RexcCore

/// The module `rust/rexc-counter` declares and calls with one call site on both platforms: Kotlin's `AdderModule`
/// (packages/dev/improve/rexc/android/rexc-test) implements the same declaration, so `Adder::add` is the same Rust function on Apple and Android
/// targets.
@RexcModule
public final class Adder: AdderSpec {
  private var jsBumps: Int32 = 0

  public func add(a: Int32, b: Int32) -> Int32 {
    a &+ b
  }

  public func bumpFromJs() throws {
    jsBumps &+= 1
  }

  public func bumpFromRust(by: Int32) throws -> Int32 {
    rustTick(by)
    return jsBumps &+ by
  }
}
