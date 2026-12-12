package rex.device

import android.graphics.SurfaceTexture
import android.view.Surface
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.runner.RunWith
import dev.improve.rex.RexHost
import dev.improve.rex.RexSharedRef
import rex.test.RexTestApp
import rex.test.RexTestModule
import rex.test.RustKit

/**
 * A platform object that only ART has: a [Surface] handed to Rust through a module's `SharedRef<Any>` member, turned
 * into an `ANativeWindow` by the NDK on a Rust thread, and a new Surface for the same window handed back. Rex knows
 * neither type; the Surface is only what the test puts in the SharedRef (rust/rex-android-testkit/src/shared_refs.rs).
 */
@RunWith(AndroidJUnit4::class)
class SharedRefSurfaceTest {
  @Test
  fun aSurfaceCrossesToRustAsAWindowAndComesBack() {
    val host = RexHost.start(RexTestApp.modules)
    val texture = SurfaceTexture(false).apply { setDefaultBufferSize(64, 32) }
    val surface = Surface(texture)
    try {
      val module = host.instance("RexTest") as RexTestModule
      module.hold(RexSharedRef(surface))

      assertEquals("64x32 back=true", RustKit.surfaceWindow(RexHost.apiPointer, host.nativePointer))
      val back = module.held()?.ref
      assertTrue(back is Surface && back !== surface && back.isValid, "handed back: $back")

      // Released on Kotlin's side: the NDK finds no window behind it.
      back.release()
      surface.release()
      module.hold(RexSharedRef(surface))
      assertEquals("no window", RustKit.surfaceWindow(RexHost.apiPointer, host.nativePointer))
    } finally {
      surface.release()
      texture.release()
      host.close()
    }
  }
}
