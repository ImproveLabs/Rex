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
@RexModule
class UptimeModule : UptimeSpec() {
  override fun uptimeMillis(): Long = SystemClock.uptimeMillis()

  override fun length(offset: Offset): Double = PointF(offset.dx.toFloat(), offset.dy.toFloat()).length().toDouble()
}
