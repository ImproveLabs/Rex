// Written by hand in the form rex-codegen generates (REX.md, Appendix A), until it generates this file.
package rex.test

import dev.improve.rex.Rex
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import io.github.expo.modules.v2.Module

@RexSpec(name = "Adder")
abstract class AdderSpec : Module() {
  @Rex @RexPin(fingerprint = "52b26b5978e441b0", shape = "(II)I")
  abstract fun add(a: Int, b: Int): Int
}
