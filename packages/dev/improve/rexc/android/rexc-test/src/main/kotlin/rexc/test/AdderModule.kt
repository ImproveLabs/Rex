package rexc.test

import io.github.expo.modules.v2.Module
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcModule

/**
 * The module `rust/rexc-counter` calls with one call site on both platforms: Swift's `Adder`
 * (rexc-apple/Sources/RexcAppleFixture) declares the same member.
 */
@RexcModule
class AdderModule : AdderSpec() {
  private var jsBumps: Int = 0

  override fun add(a: Int, b: Int): Int = a + b

  override fun bumpFromJs() {
    jsBumps++
  }

  override fun bumpFromRust(by: Int): Int {
    onRustTick(by)
    return jsBumps + by
  }
}
