package rexc.device

import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import dev.improve.rexc.RexcHost
import dev.improve.rexc.extra.UptimeModule
import rexc.test.RustKit

/**
 * A module from an Android library whose bodies call android.* classes (SystemClock, PointF), started
 * from its generated registration list, and called from Rust through the caller API its declaration expands to.
 * Nothing on the way reads an annotation or reflects on a method.
 */
@RunWith(AndroidJUnit4::class)
class AndroidLibraryModuleTest {
  @Test
  fun rustCallsAnAndroidLibraryModuleThroughItsCompileTimeBindings() {
    RexcHost.start(RexcDeviceApp.modules).use { host ->
      assertTrue(host.instance("Uptime") is UptimeModule, "started: ${host.moduleNames}")
      assertEquals("uptimePositive=true|length=5.0", RustKit.uptime(host))
    }
  }
}
