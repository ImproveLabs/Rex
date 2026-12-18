package rexc.test

import dev.improve.rexc.RexcHost
import kotlin.test.Test
import kotlin.test.assertEquals

/** Rust calls `Reaches.widen` with every case of the union `Reach`, and reads each case back. */
class ReachesTest {
  @Test
  fun `every case of a union crosses both ways`() {
    RexcHost.start(listOf(ReachModule::class.java)).use { host ->
      assertEquals(
        "Start { online: false } Span { from: 0, to: 2 } Span { from: 0, to: 1 } Span { from: 0, to: 3 }",
        RustKit.reaches(host),
      )
    }
  }
}
