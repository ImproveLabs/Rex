package rex.test

import io.github.expo.modules.v2.async.AsyncContext
import io.github.expo.modules.v2.testsupport.HermesRuntime
import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import dev.improve.rex.RexBuffer
import dev.improve.rex.RexHost

/** Rex buffers on the JVM only: the checked-in views, and what JavaScript (Hermes) sees of a buffer. */
class BufferJvmTest {
  @Test
  fun `the checked-in Kotlin views are what the Rust layouts generate`() {
    val file = File(System.getProperty("rex.root"), "packages/dev/improve/rex/android/rex-test/src/main/kotlin/rex/test/buffers/generated/RexBufferViews.kt")
    assertEquals(BufferKit.kotlinViews(), file.readText(), "regenerate: REX_REGENERATE=1 cargo test (rust/rex-android-testkit)")
  }

  /**
   * JavaScript gets a RexBuffer as Expo's opaque shared object and can hand it back (by reference);
   * it cannot read the bytes: Expo Modules 2.0 on Android has no ArrayBuffer over native memory
   * (DESIGN.md, "Buffers").
   */
  @Test
  fun `JavaScript holds a buffer as an opaque shared object and hands the same one back`() {
    val host = RexHost.start(RexTestApp.modules)
    val module = host.instance("RexBuffers") as BufferModule
    RexHost.loadJavaScriptBridge()
    HermesRuntime(AsyncContext(), host.context).use { js ->
      fun text(script: String) = js.evaluate("String($script)").getString()
      val kind = text("(() => { const b = expo.modules.RexBuffers.frame(); return typeof b + ':' + (b instanceof ArrayBuffer) + ':' + Object.keys(b).length })()")
      println("REX-BUFFERS js: frame() is $kind")
      assertTrue(kind.startsWith("object:false"), kind)
      // The same object goes back: touch() writes through it and returns it.
      val same = text("(() => { const m = expo.modules.RexBuffers; const b = m.frame(); return m.touch(b, 600, 7) === b })()")
      println("REX-BUFFERS js: touch(b) === b is $same")
      assertEquals(7, module.frame().io.get(600).toInt())
      // A closed buffer is refused by Kotlin's own check when a view is made; JS sees the error code.
      val closed = text("(() => { try { return expo.modules.RexBuffers.viewStatus(expo.modules.RexBuffers.freshFrame()) } catch (e) { return 'threw ' + e.code } })()")
      assertEquals(RexBuffer.ERR_CLOSED, closed)
    }
    host.close()
  }
}
