package dev.improve.rex.extra

import android.graphics.PointF
import android.os.SystemClock
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import dev.improve.rex.Rex
import dev.improve.rex.RexModule

@Record
data class Offset(val dx: Double, val dy: Double)

/**
 * A module whose bodies use android.* classes: it exists only on Android, so its Rust bindings
 * cannot come from a host running on a desktop JVM.
 */
@RexModule(name = "Uptime")
class UptimeModule : Module() {
  /** Milliseconds since boot, from android.os.SystemClock. */
  @Rex
  fun uptimeMillis(): Long = SystemClock.uptimeMillis()

  /** Length of an offset, through android.graphics.PointF. */
  @Rex
  fun length(offset: Offset): Double = PointF(offset.dx.toFloat(), offset.dy.toFloat()).length().toDouble()
}
