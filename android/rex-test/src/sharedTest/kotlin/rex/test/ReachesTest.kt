package rex.test

import dev.improve.rex.RexHost
import kotlin.test.Test
import kotlin.test.assertEquals

/** Rust calls `Reaches.widen` with every case of the union `Reach`, and reads each case back. */
class ReachesTest {
  @Test
  fun `a union with a tag, a one-value case and a record case crosses both ways`() {
    RexHost.start(listOf(ReachModule::class.java)).use { host ->
      assertEquals(
        "Start { online: false } Span { from: 0, to: 2 } Span { from: 0, to: 1 } Span { from: 0, to: 3 }",
        RustKit.reaches(host),
      )
    }
  }
}
