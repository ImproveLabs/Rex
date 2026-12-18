// Written by hand in the form rexc-codegen generates (REXC.md, Appendix A): the Spec of a declaration that changed
// after the Rust bindings of `RexcTest` were built, which DriftTest binds those bindings against. A member whose
// declaration is unchanged keeps the fingerprint RexcTestSpec pins; a changed one has a new one.
package rexc.test

import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcPin
import dev.improve.rexc.RexcSpec
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module

@RexcSpec(name = "RexcTestDrifted")
abstract class RexcTestDriftedSpec : Module() {
  @Event @RexcPin(fingerprint = "7d443d8cfbd75a0e")
  val onTick = event<Tick2>()

  /** A slot type changed: the JNI shape changes from (II)I to (ID)I. */
  @Rexc @RexcPin(fingerprint = "52a1dd1a5625691b", shape = "(ID)I")
  abstract fun add(a: Int, b: Double): Int

  /** Unchanged. */
  @Rexc @RexcPin(fingerprint = "dba93b11ebe824ad", shape = "(DD)D")
  abstract fun scale(x: Double, by: Double): Double

  /** The record grew a field: same shape (b)b, different buffer layout. */
  @Rexc @RexcPin(fingerprint = "450d9e9dc53641d4", shape = "(b)b")
  abstract fun centroid(points: List<Point3>): Point

  /** An enum's raw value changed: same shape, different bytes. */
  @Rexc @RexcPin(fingerprint = "b3e2bc7baf7b585d", shape = "(bb)S")
  abstract fun describe(mode: Mode2, target: Target): String
}
