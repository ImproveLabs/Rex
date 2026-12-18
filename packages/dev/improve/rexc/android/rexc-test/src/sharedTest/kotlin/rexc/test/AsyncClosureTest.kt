package rexc.test

import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import dev.improve.rexc.RexcClosureCalls
import dev.improve.rexc.RexcHost

/**
 * Rust futures behind Kotlin closure parameters whose method is `suspend`, and Kotlin
 * `Promise<T>` results awaited from Rust: success ready and late, errors, cancellation from each
 * side, the closure dropped while a call is pending, and values over 256 KiB. Runs on the desktop
 * JVM and on ART.
 */
class AsyncClosureTest {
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
  fun `Rust futures stand in for suspend and Promise lambdas and Promise results are Rust futures`() {
    val report = RustKit.asyncClosures(host)
    println(report)
    val lines = report.lines()
    fun line(prefix: String) = lines.single { it.startsWith(prefix) }.removePrefix(prefix).trim()

    assertEquals("\"42\"", line("ready:"))
    assertEquals("\"84\"", line("pending:"))
    assertEquals("\"error E_ASYNC: bad 0\"", line("error now:"))
    assertEquals("\"error E_ASYNC: bad 1\"", line("error later:"))
    assertEquals("\"cancelled: rust gave up\"", line("rust cancels:"))
    // Kotlin's withTimeout cancels the coroutine; Rust drops the future and nothing settles.
    assertEquals("\"timeout\"", line("kotlin cancels:"))
    assertEquals("true pending=0", line("future dropped:"))
    // Dropping the closure revokes it for new calls; the pending call still finishes.
    assertEquals("()", line("onAsync:"))
    assertEquals("started=true result=\"50\"", line("dropped while pending:"))
    assertEquals("\"error ERR_REXC_CLOSURE_DROPPED: the Rust closure behind this lambda was dropped\"", line("after drop:"))
    // A suspend function that delays and may throw.
    assertEquals("12", line("tripleLater:"))
    assertEquals("Err(E_NEGATIVE)", line("tripleLater rejects:"))
    assertEquals("6", line("after abandoning one:"))
    // A suspend closure type given a Rust async closure; the module awaits it for Rust.
    assertEquals("7", line("relay now:"))
    assertEquals("14", line("relay later:"))
    assertEquals("Err(E_ASYNC)", line("relay error:"))
    assertEquals("Err(ERR_CANCELED)", line("relay rust cancels:"))
    // Over 256 KiB.
    assertEquals("300000", line("sync closure 300 KB argument:"))
    assertEquals("600000", line("async 300 KB in, 600 KB out now:"))
    assertEquals("600000", line("async 300 KB in, 600 KB out later:"))
    assertEquals("\"2\"", line("small after:"))
    assertEquals("0", line("pending at end:"))
    assertEquals(0, RexcClosureCalls.pendingCount)
  }
}
