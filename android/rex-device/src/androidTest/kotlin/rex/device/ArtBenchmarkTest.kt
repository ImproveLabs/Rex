package rex.device

import android.os.Build
import android.os.Debug
import android.os.SystemClock
import android.util.Log
import kotlin.test.Test
import kotlin.test.assertTrue
import dev.improve.rex.RexHost
import rex.test.ClosureBench
import rex.test.RexTestApp
import rex.test.RustKit

/**
 * Cost per call on ART, both directions, beside their floors. Every series runs [ROUNDS] rounds of
 * [CALLS] calls after a warm-up and is reported as median and min ns per call (the headset's thermal
 * state moves single rounds), plus JVM bytes allocated per call. Lines are logged under RexBench.
 */
class ArtBenchmarkTest {
  private fun log(line: String) {
    Log.i("RexBench", line)
    println("RexBench $line")
  }

  @Suppress("DEPRECATION") // Debug's per-thread allocation counters are deprecated but still count on ART.
  private fun allocatedBytes(block: () -> Unit): Long {
    Debug.startAllocCounting()
    Debug.resetThreadAllocSize()
    block()
    val bytes = Debug.getThreadAllocSize().toLong()
    Debug.stopAllocCounting()
    return bytes
  }

  private class Series(val name: String, val run: (Int) -> Unit) {
    val nanos = ArrayList<Double>()
    var bytesPerCall = 0.0
  }

  private fun report(series: Series) {
    val sorted = series.nanos.sorted()
    val median = if (sorted.size % 2 == 1) sorted[sorted.size / 2] else (sorted[sorted.size / 2 - 1] + sorted[sorted.size / 2]) / 2
    log(
      "%-34s median %8.1f ns  min %8.1f ns  rounds %d  alloc %.1f B/call  all %s".format(
        series.name, median, sorted.first(), sorted.size, series.bytesPerCall,
        series.nanos.joinToString(",") { "%.0f".format(it) },
      ),
    )
  }

  @Test
  fun costPerCallOnArt() {
    log("device=${Build.MANUFACTURER} ${Build.MODEL} sdk=${Build.VERSION.SDK_INT} abi=${Build.SUPPORTED_ABIS.first()}")
    RexHost.start(RexTestApp.modules).use { host ->
      val handlers = ClosureBench.install(host)
      val all = listOf(
        Series("rust->kotlin add(Int,Int)") { n -> RustKit.loop(host, 0, n) },
        Series("rust->kotlin counter (property get)") { n -> RustKit.loop(host, 3, n) },
        Series("rust->kotlin greet(String)") { n -> RustKit.loop(host, 1, n) },
        Series("rust->kotlin centroid(List<Point>)") { n -> RustKit.loop(host, 2, n) },
        Series("floor: raw JNI static call from Rust") { n -> RustKit.rawFloor(n) },
        Series("kotlin->rust closure (Int)->Int") { n -> ClosureBench.loop(handlers, 0, n) },
        Series("kotlin->rust closure (KeyEvent)->Boolean") { n -> ClosureBench.loop(handlers, 1, n) },
        Series("floor: static external fun (I)I") { n -> ClosureBench.loop(handlers, 2, n) },
      )
      for (series in all) {
        series.run(WARMUP)
        series.bytesPerCall = allocatedBytes { series.run(ALLOC_CALLS) }.toDouble() / ALLOC_CALLS
      }
      // Rounds interleave the series, so a thermal or scheduling change spreads over all of them.
      repeat(ROUNDS) {
        for (series in all) {
          if (series.name.startsWith("floor: raw JNI")) {
            // Timed inside Rust: rawFloor returns ns per call.
            series.nanos += RustKit.rawFloor(CALLS)
          } else {
            val start = SystemClock.elapsedRealtimeNanos()
            series.run(CALLS)
            series.nanos += (SystemClock.elapsedRealtimeNanos() - start).toDouble() / CALLS
          }
        }
      }
      all.forEach(::report)
      assertTrue(all.all { it.nanos.size == ROUNDS })
    }
  }

  private companion object {
    const val ROUNDS = 7
    const val CALLS = 500_000
    const val WARMUP = 100_000
    const val ALLOC_CALLS = 100_000
  }
}
