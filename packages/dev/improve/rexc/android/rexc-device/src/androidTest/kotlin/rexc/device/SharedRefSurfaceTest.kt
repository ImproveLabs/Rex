package rexc.device

import android.graphics.SurfaceTexture
import android.view.Surface
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.runner.RunWith
import dev.improve.rexc.RexcHost
import dev.improve.rexc.RexcSharedRef
import rexc.test.RexcTestModule
import rexc.test.RustKit

/**
 * A platform object that only ART has: a [Surface] handed to Rust through a module's `SharedRef<Any>` member, turned
 * into an `ANativeWindow` by the NDK on a Rust thread, and a new Surface for the same window handed back. Rexc knows
 * neither type; the Surface is only what the test puts in the SharedRef (rust/rexc-android-testkit/src/shared_refs.rs).
 */
@RunWith(AndroidJUnit4::class)
class SharedRefSurfaceTest {
  @Test
  fun aSurfaceCrossesToRustAsAWindowAndComesBack() {
    val host = RexcHost.start(RexcDeviceApp.modules)
    val texture = SurfaceTexture(false).apply { setDefaultBufferSize(64, 32) }
    val surface = Surface(texture)
    try {
      val module = host.instance("RexcTest") as RexcTestModule
      module.hold(RexcSharedRef(surface))

      assertEquals("64x32 back=true", RustKit.surfaceWindow(RexcHost.apiPointer, host.nativePointer))
      val back = module.held()?.ref
      assertTrue(back is Surface && back !== surface && back.isValid, "handed back: $back")

      // Released on Kotlin's side: the NDK finds no window behind it.
      back.release()
      surface.release()
      module.hold(RexcSharedRef(surface))
      assertEquals("no window", RustKit.surfaceWindow(RexcHost.apiPointer, host.nativePointer))
    } finally {
      surface.release()
      texture.release()
      host.close()
    }
  }
}
