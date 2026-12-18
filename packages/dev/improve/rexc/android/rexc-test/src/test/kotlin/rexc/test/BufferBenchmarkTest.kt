package rexc.test

import kotlin.test.Test
import kotlin.test.assertTrue
import dev.improve.rexc.RexcHost

/** Rexc buffers on the JVM: Kotlin's side ([BufferBench]) and Rust's side (`buffers::bench`), with floors. */
class BufferBenchmarkTest {
  @Test
  fun `buffer costs beside their floors and the copying paths`() {
    val host = RexcHost.start(RexcTestApp.modules)
    val (all, close) = BufferBench.series(host, noCall = true)
    try {
      BufferBench.run(all, rounds = 7, calls = 200_000)
      all.forEach { println("REXC-BUFFERS-BENCH jvm ${it.line()}") }
      assertTrue(all.all { it.nanos.size == 7 })
    } finally {
      close()
    }
    BufferBench.rustLines(host, rounds = 9, iterations = 2_000_000).forEach { println("REXC-BUFFERS-BENCH jvm $it") }
    for (len in listOf(1 shl 20, 16 shl 20)) {
      val report = BufferKit.callScoped(host, len)
      println("REXC-BUFFERS-BENCH jvm call-scoped ${len shr 20} MB: echo(RexcBuffer) ${report["echo_ns"]} ns, echoBytes(ByteArray) ${report["echo_bytes_ns"]} ns")
    }
    println("REXC-BUFFERS-BENCH jvm floor raw JNI static call from Rust: %.1f ns".format(RustKit.rawFloor(1_000_000)))
  }
}
