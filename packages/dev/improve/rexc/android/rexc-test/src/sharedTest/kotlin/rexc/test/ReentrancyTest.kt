package rexc.test

import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import dev.improve.rexc.RexcHost

/**
 * Kotlin calls a Rust handler, which calls a `@Rexc` member, which makes Kotlin call the same handler again
 * ([Reentrancy]), for a plain closure and a primitive `fun interface`. Runs on the desktop JVM and on ART; the
 * device's main thread is `MainThreadReentrancyTest` (rexc-device).
 */
class ReentrancyTest {
  private lateinit var host: RexcHost

  @BeforeTest
  fun start() {
    host = RexcHost.start(RexcTestApp.modules)
  }

  @AfterTest
  fun stop() {
    host.close()
  }

  @Test
  fun `a handler Kotlin calls re-enters itself through a Rexc member and both levels return`() {
    val report = Reentrancy.run(host) { it() }
    println("RexcReentrancy: $report")
    assertEquals(Reentrancy.EXPECTED, report.substringAfter('|'), report)
  }

  @Test
  fun `the same three times from a thread Kotlin started`() {
    repeat(3) {
      val report = Reentrancy.run(host) { block -> thread(name = "kotlin-worker") { block() }.join() }
      assertEquals("thread=kotlin-worker|${Reentrancy.EXPECTED}", report)
    }
  }
}
