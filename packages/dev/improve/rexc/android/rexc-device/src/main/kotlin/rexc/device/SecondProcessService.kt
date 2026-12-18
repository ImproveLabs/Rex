package rexc.device

import android.app.Application
import android.app.Service
import android.content.Intent
import android.os.Binder
import android.os.IBinder
import android.os.Parcel
import android.os.Process
import dev.improve.rexc.RexcAndroidContext
import dev.improve.rexc.RexcHost
import rexc.test.RexcTestModule
import rexc.test.RustKit

/**
 * A service in a process of its own (`android:process=":second"` in the manifest), with no activity and no JavaScript
 * runtime: it starts its own Rexc host when the process creates it, as an app's service would in `onCreate`, and
 * answers [REPORT] with what Rust could and could not do there. `SecondProcessTest` binds it from the main process
 * while that process's own host runs.
 */
class SecondProcessService : Service() {
  private lateinit var host: RexcHost
  private lateinit var hostBefore: String

  override fun onCreate() {
    super.onCreate()
    hostBefore = if (RexcAndroidContext.current == null) "none" else "one"
    host = RexcAndroidContext.start(application, RexcDeviceApp.modules)
  }

  override fun onBind(intent: Intent): IBinder = object : Binder() {
    override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int): Boolean {
      if (code != REPORT) return super.onTransact(code, data, reply, flags)
      reply?.writeString(runCatching(::report).getOrElse { "failed: ${it.stackTraceToString()}" })
      return true
    }
  }

  /** `key=value` lines, then the closure report after a `--- closures` line. */
  private fun report(): String {
    val sync = RustKit.sync(host).lines().filter { it.startsWith("add=") || it.startsWith("counterAfter=") }
    val module = host.instance("RexcTest") as RexcTestModule
    return listOf(
      "pid=${Process.myPid()}",
      "process=${Application.getProcessName()}",
      "hostBefore=$hostBefore",
      "loaded=" + LIBRARIES.filter(RexcHost::isLibraryLoaded),
      "sync=" + sync.joinToString(","),
      "counter=${module.counter}",
      "service=" + RustKit.serviceProcess(host),
      "--- closures",
      RustKit.closures(host),
    ).joinToString("\n")
  }

  override fun onDestroy() {
    host.close()
    super.onDestroy()
  }

  companion object {
    const val REPORT = IBinder.FIRST_CALL_TRANSACTION

    /** What a process that attaches JavaScript loads; a service's process loads none of it. */
    val LIBRARIES = listOf("hermes", "jsi", "reactnative")
  }
}
