package rex.test

import io.github.expo.modules.v2.Module
import dev.improve.rex.Rex
import dev.improve.rex.RexModule

/**
 * The module `rust/rex-counter` calls with one call site on both platforms: Swift's `Adder`
 * (rex-apple/Sources/RexAppleFixture) declares the same member.
 */
@RexModule
class AdderModule : AdderSpec() {
  override fun add(a: Int, b: Int): Int = a + b
}
