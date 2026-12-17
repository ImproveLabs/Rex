// Written by hand in the form rex-codegen generates (REX.md, Appendix A): the Spec of a declaration that changed
// after the Rust bindings of `RexTest` were built, which DriftTest binds those bindings against. A member whose
// declaration is unchanged keeps the fingerprint RexTestSpec pins; a changed one has a new one.
package rex.test

import dev.improve.rex.Rex
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module

@RexSpec(name = "RexTestDrifted")
abstract class RexTestDriftedSpec : Module() {
  @Event @RexPin(fingerprint = "7d443d8cfbd75a0e")
  val onTick = event<Tick2>()

  /** A slot type changed: the JNI shape changes from (II)I to (ID)I. */
  @Rex @RexPin(fingerprint = "52a1dd1a5625691b", shape = "(ID)I")
  abstract fun add(a: Int, b: Double): Int

  /** Unchanged. */
  @Rex @RexPin(fingerprint = "dba93b11ebe824ad", shape = "(DD)D")
  abstract fun scale(x: Double, by: Double): Double

  /** The record grew a field: same shape (b)b, different buffer layout. */
  @Rex @RexPin(fingerprint = "450d9e9dc53641d4", shape = "(b)b")
  abstract fun centroid(points: List<Point3>): Point

  /** An enum's raw value changed: same shape, different bytes. */
  @Rex @RexPin(fingerprint = "b3e2bc7baf7b585d", shape = "(bb)S")
  abstract fun describe(mode: Mode2, target: Target): String
}
