package rex.device

import android.os.Build
import android.os.SystemClock
import android.util.Log
import kotlin.test.Test
import kotlin.test.assertTrue
import dev.improve.rex.RexHost
import rex.test.BufferBench
import rex.test.BufferKit
import rex.test.RexTestApp
import rex.test.RustKit
import rex.test.rustLines

/**
 * Rex buffers on ART: field access through generated views beside bare buffers and arrays, the
 * Kotlin-driven and no-call frames beside the copying path, and Rust's side (typed view beside a bare
 * pointer, the hand-over call, the Rust-driven frame beside the copying ByteArray path). Lines are
 * logged under RexBench, prefixed "buffers".
 */
class BufferArtBenchmarkTest {
  private fun log(line: String) {
    Log.i("RexBench", "buffers $line")
    println("RexBench buffers $line")
  }

  @Test
  fun bufferCostsOnArt() {
    log("device=${Build.MANUFACTURER} ${Build.MODEL} sdk=${Build.VERSION.SDK_INT} abi=${Build.SUPPORTED_ABIS.first()}")
    log("snapshot checks default=${dev.improve.rex.RexSnapshot.checks} (app debuggable=${dev.improve.rex.RexSnapshot.appIsDebuggable()}); the bench names the mode on each snapshot line")
    RexHost.start(RexTestApp.modules).use { host ->
      val (all, close) = BufferBench.series(host, noCall = Build.VERSION.SDK_INT >= 33)
      try {
        BufferBench.run(all, rounds = 7, calls = 100_000) { SystemClock.elapsedRealtimeNanos() }
        all.forEach { log(it.line()) }
        assertTrue(all.all { it.nanos.size == 7 })
      } finally {
        close()
      }
      BufferBench.rustLines(host, rounds = 9, iterations = 1_000_000).forEach(::log)
      for (len in listOf(1 shl 20, 16 shl 20)) {
        val report = BufferKit.callScoped(host, len)
        log("call-scoped ${len shr 20} MB: same address ${report["same_address_in_kotlin"]}/${report["same_address_returned"]}, echo(RexBuffer) ${report["echo_ns"]} ns, echoBytes(ByteArray) ${report["echo_bytes_ns"]} ns")
      }
      log("floor raw JNI static call from Rust: %.1f ns".format(RustKit.rawFloor(1_000_000)))
    }
  }
}
