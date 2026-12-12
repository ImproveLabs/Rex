// Written by hand in the form rex-codegen generates (REX.md, Appendix A), until it generates this file.
package dev.improve.rex.extra

import android.graphics.PointF
import android.os.SystemClock
import dev.improve.rex.Rex
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import io.github.expo.modules.v2.Module

@RexSpec(name = "Uptime")
abstract class UptimeSpec : Module() {
  /** Milliseconds since boot, from android.os.SystemClock. */
  @Rex @RexPin(fingerprint = "f6d0ea7c36c2ddce", shape = "()J")
  abstract fun uptimeMillis(): Long

  /** Length of an offset, through android.graphics.PointF. */
  @Rex @RexPin(fingerprint = "4ff3a46f522e6057", shape = "(b)D")
  abstract fun length(offset: Offset): Double
}
