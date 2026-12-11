package rex.device

import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import dev.improve.rex.RexHost
import dev.improve.rex.extra.UptimeModule
import rex.test.RexTestApp
import rex.test.RustKit

/**
 * A module from an Android library whose bodies call android.* classes (SystemClock, PointF), found
 * by discovery and called from Rust through bindings generated from the library's compile-time
 * manifest. Nothing on the way reads an annotation or reflects on a method.
 */
@RunWith(AndroidJUnit4::class)
class AndroidLibraryModuleTest {
  @Test
  fun rustCallsAnAndroidLibraryModuleThroughItsCompileTimeBindings() {
    RexHost.start(RexTestApp.modules).use { host ->
      assertTrue(host.instance("Uptime") is UptimeModule, "discovered: ${host.moduleNames}")
      assertEquals("uptimePositive=true|length=5.0", RustKit.uptime(host))
    }
  }
}
