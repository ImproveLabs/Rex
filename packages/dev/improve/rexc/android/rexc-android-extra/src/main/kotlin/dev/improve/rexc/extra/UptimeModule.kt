package dev.improve.rexc.extra

import android.graphics.PointF
import android.os.SystemClock
import io.github.expo.modules.v2.Module
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcModule

/**
 * A module whose bodies use android.* classes: it exists only on Android, so its Rust bindings
 * cannot come from a host running on a desktop JVM.
 */
@RexcModule
class UptimeModule : UptimeSpec() {
  override fun uptimeMillis(): Long = SystemClock.uptimeMillis()

  override fun length(offset: Offset): Double = PointF(offset.dx.toFloat(), offset.dy.toFloat()).length().toDouble()
}
