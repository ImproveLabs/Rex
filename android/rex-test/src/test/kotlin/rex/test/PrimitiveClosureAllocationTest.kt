package rex.test

import java.lang.management.ManagementFactory
import kotlin.test.Test
import kotlin.test.assertTrue
import dev.improve.rex.RexHost

/**
 * A Rust closure behind a primitive `fun interface` allocates nothing per call on the JVM, where the same closure
 * behind a lambda `(Int) -> Int` boxes its argument and result: `IntToInt`, `Action` (nothing in or out) and `Ready`
 * (nothing in, a `Boolean` out). The ART suite asserts the same on a device (`ArtBenchmarkTest`).
 */
class PrimitiveClosureAllocationTest {
  @Test
  fun `a primitive fun interface calls Rust with nothing allocated`() {
    RexHost.start(RexTestApp.modules).use { host ->
      val handlers = ClosureBench.install(host)
      val threads = ManagementFactory.getThreadMXBean() as com.sun.management.ThreadMXBean
      fun bytesPerCall(kind: Int): Double {
        ClosureBench.loop(handlers, kind, 200_000) // warm up: the JIT compiles the loop and the lambda
        val n = 100_000
        val before = threads.getThreadAllocatedBytes(Thread.currentThread().id)
        ClosureBench.loop(handlers, kind, n)
        return (threads.getThreadAllocatedBytes(Thread.currentThread().id) - before).toDouble() / n
      }
      val primitive = bytesPerCall(3)
      val action = bytesPerCall(4)
      val ready = bytesPerCall(5)
      val boxed = bytesPerCall(0)
      println(
        "REX-BENCH closure alloc: primitive IntToInt %.2f B/call, Action ()->Unit %.2f B/call, Ready ()->Boolean %.2f B/call, lambda (Int)->Int %.2f B/call"
          .format(primitive, action, ready, boxed),
      )
      // Below one byte a call: a stray allocation of the measuring itself, never one per call.
      assertTrue(primitive < 1.0, "the primitive path allocated $primitive bytes per call")
      assertTrue(action < 1.0, "the Action path allocated $action bytes per call")
      assertTrue(ready < 1.0, "the Ready path allocated $ready bytes per call")
      assertTrue(boxed >= 16.0, "the boxed path allocated only $boxed bytes per call: the measure is broken")
    }
  }
}
