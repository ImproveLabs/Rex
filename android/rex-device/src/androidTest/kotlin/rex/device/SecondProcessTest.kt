package rex.device

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.IBinder
import android.os.Parcel
import android.os.Process
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue
import org.junit.runner.RunWith
import dev.improve.rex.RexAndroidContext
import rex.test.RexTestApp
import rex.test.RexTestModule
import rex.test.RustKit

/**
 * Rex in a second process of the app: [SecondProcessService] runs in `:second`, with no activity and no JavaScript,
 * and starts a host of its own there while this (main) process's host runs. Rust calls its modules and Kotlin calls
 * Rust's closures in that process; nothing is shared with this one; and what the process lacks fails with a code.
 */
@RunWith(AndroidJUnit4::class)
class SecondProcessTest {
  private class Connection : ServiceConnection {
    val connected = CountDownLatch(1)
    @Volatile var binder: IBinder? = null

    override fun onServiceConnected(name: ComponentName, service: IBinder) {
      binder = service
      connected.countDown()
    }

    override fun onServiceDisconnected(name: ComponentName) {
      binder = null
    }
  }

  private fun report(binder: IBinder): String {
    val data = Parcel.obtain()
    val reply = Parcel.obtain()
    try {
      check(binder.transact(SecondProcessService.REPORT, data, reply, 0)) { "the service did not answer" }
      return checkNotNull(reply.readString())
    } finally {
      data.recycle()
      reply.recycle()
    }
  }

  @Test
  fun aServiceInItsOwnProcessStartsItsOwnHostWhileTheMainProcessRunsOne() {
    val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as Application
    val host = RexAndroidContext.start(app, RexTestApp.modules)
    val connection = Connection()
    try {
      val main = host.instance("RexTest") as RexTestModule
      main.counter = 7

      assertTrue(app.bindService(Intent(app, SecondProcessService::class.java), connection, Context.BIND_AUTO_CREATE))
      assertTrue(connection.connected.await(30, TimeUnit.SECONDS), "the service did not connect")
      val binder = checkNotNull(connection.binder)

      val report = report(binder)
      println("RexSecondProcess: $report")
      val (fields, closures) = report.split("\n--- closures\n").let { it[0] to it.getOrElse(1) { "" } }
      val values = fields.lines().associate { it.substringBefore('=') to it.substringAfter('=') }

      // Its own process, which started its own host: none was there before, and no JavaScript library is loaded.
      assertNotEquals(Process.myPid().toString(), values["pid"], report)
      assertEquals("${app.packageName}:second", values["process"], report)
      assertEquals("none", values["hostBefore"], report)
      assertEquals("[]", values["loaded"], report)
      // Rust calls the modules of that host, and Kotlin calls the Rust closures Rust hands it.
      assertEquals("add=5,counterAfter=41", values["sync"], report)
      assertEquals("41", values["counter"], report)
      fun closure(prefix: String) = closures.lines().single { it.startsWith(prefix) }.removePrefix(prefix).trim()
      assertEquals("true", closure("pressKey(4):"), report)
      assertEquals("true", closure("ran on Kotlin's thread:"), report)
      assertEquals("Err(ERR_REX_CLOSURE_DROPPED)", closure("after drop pressKey(2):"), report)
      // What the process lacks is an error with a code, not a crash; the rest of the module works.
      assertEquals(
        "current=this host|activities=0|front=Err(ERR_NO_ACTIVITY)|react=Err(ERR_NO_REACT_CONTEXT)|" +
          "env=package=${app.packageName}|front=none",
        values["service"],
        report,
      )

      // Nothing is shared: Rust set the service process's counter to 41, and this process's is still 7.
      assertEquals(7, main.counter)
      assertTrue("counterAfter=41" in RustKit.sync(host))
      assertEquals(41, main.counter)

      // The service's host stays up between calls.
      val again = report(binder).lines().associate { it.substringBefore('=') to it.substringAfter('=') }
      assertEquals(values["pid"], again["pid"])
      assertEquals("add=5,counterAfter=41", again["sync"])
    } finally {
      runCatching { app.unbindService(connection) }
      host.close()
    }
  }
}
