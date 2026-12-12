// Written by hand in the form rex-codegen generates (REX.md, Appendix A), until it generates this file.
package rex.extra

import dev.improve.rex.Rex
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import io.github.expo.modules.v2.Module

@RexSpec(name = "Clipboard")
abstract class ClipboardSpec : Module() {
  @Rex @RexPin(fingerprint = "9e64626da4582e49", shape = "(b)V")
  abstract fun write(value: String)

  @Rex @RexPin(fingerprint = "1e5c2dbfbeb5543c", shape = "()S")
  abstract fun read(): String
}
