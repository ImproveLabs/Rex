package rexc.device

import android.os.Looper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.runner.RunWith
import dev.improve.rexc.RexcHost
import rexc.test.Reentrancy

/**
 * [Reentrancy] on the device's main thread, where a key event reaches a key handler: Kotlin calls the Rust handler,
 * Rust calls a `@Rexc` member, the member makes Kotlin call the same handler again, and both return - for a plain
 * closure and a primitive `fun interface`.
 */
@RunWith(AndroidJUnit4::class)
class MainThreadReentrancyTest {
  @Test
  fun aKeyHandlerReEntersItselfOnTheMainThread() {
    val host = RexcHost.start(RexcDeviceApp.modules)
    try {
      var onMain = false
      val report = Reentrancy.run(host) { block ->
        InstrumentationRegistry.getInstrumentation().runOnMainSync {
          onMain = Looper.myLooper() == Looper.getMainLooper()
          block()
        }
      }
      println("RexcReentrancy main: $report")
      assertTrue(onMain)
      assertEquals("thread=main|${Reentrancy.EXPECTED}", report)
    } finally {
      host.close()
    }
  }
}
