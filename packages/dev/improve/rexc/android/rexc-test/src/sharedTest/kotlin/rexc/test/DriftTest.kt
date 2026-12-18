package rexc.test

import io.github.expo.modules.v2.Enumerable
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Record
import kotlin.test.Test
import kotlin.test.assertTrue
import dev.improve.rexc.RexcHost
import dev.improve.rexc.RexcModule

@Record
data class Point3(val x: Double, val y: Double, val z: Double)

@Record
data class Tick2(val count: Long, val label: String)

enum class Mode2(val value: String) : Enumerable {
  FAST("quick"),
  SLOW("slow"),
}

/**
 * `RexcTestModule`, implementing a declaration edited after the Rust bindings were built
 * (`RexcTestDriftedSpec`). The Rust side is unchanged: the generated `RexcTest` bindings bind against
 * this module by name.
 */
@RexcModule
class DriftedModule : RexcTestDriftedSpec() {
  override fun add(a: Int, b: Double): Int = a + b.toInt()

  override fun scale(x: Double, by: Double): Double = x * by

  /** Now JavaScript-only. */
  @JS
  fun maybeGreet(name: String?): String? = name

  override fun centroid(points: List<Point3>): Point = Point(points.sumOf { it.x } / points.size, points.sumOf { it.z } / points.size)

  override fun describe(mode: Mode2, target: Target): String = mode.value
}

class DriftTest {
  @Test
  fun `generated Rust that drifted from the module fails at bind time with the member named`() {
    RexcHost.start(listOf(DriftedModule::class.java)).use { host ->
      val report = RustKit.drift(host, "RexcTestDrifted")
      println(report)
      val lines = report.lines()
      fun line(prefix: String) = lines.single { it.startsWith(prefix) }

      assertTrue(line("bind_as=").contains("ERR_REXC_DRIFT: RexcTestDrifted.add changed its JNI shape"), report)
      assertTrue(line("Function add:").contains("generated for (II)I, the module now has (ID)I ((Int,Double)->Int)"), report)
      assertTrue(line("Function scale:").endsWith("ok"), report)
      assertTrue(line("Function greet:").contains("ERR_REXC_NO_MEMBER: RexcTestDrifted has no function 'greet'"), report)
      assertTrue(line("Function maybeGreet:").contains("is JavaScript-only (@JS)"), report)
      assertTrue(line("Function centroid:").contains("ERR_REXC_DRIFT: RexcTestDrifted.centroid changed its types"), report)
      assertTrue(line("Function centroid:").contains("List<Point3{x:Double,y:Double,z:Double}>"), report)
      assertTrue(line("Function describe:").contains("Mode2{quick|slow}"), report)
      assertTrue(line("Getter counter:").contains("ERR_REXC_NO_MEMBER"), report)
      assertTrue(line("event tick:").contains("ERR_REXC_DRIFT: RexcTestDrifted.tick changed its payload"), report)
      // What the checks exist for: bound by shape only, the same call misreads the buffer, and with
      // no check at all a changed slot type passes a wrong value. Neither crashes, neither is caught.
      assertTrue(line("unchecked centroid:").isNotEmpty(), report)
      assertTrue(line("unchecked add:") == "unchecked add: 2", report)
    }
  }
}
