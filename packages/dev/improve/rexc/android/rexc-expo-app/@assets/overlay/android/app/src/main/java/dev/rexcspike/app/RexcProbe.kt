package dev.rexcspike.app

import android.app.Application
import android.os.Debug
import android.os.SystemClock
import com.facebook.react.ReactHost
import dev.rexcspike.module.RexcSpikeModule
import dev.rexcspike.module.RexcSpikeRust
import dev.rexcspike.module.SpikeStats
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import dev.improve.rexc.RexcAndroidContext

/**
 * What the instrumentation tests drive, in the app's own code so a minified (R8) build is tested
 * the way it ships: the tests call only this object (kept by name) and compare strings.
 */
object RexcProbe {
  /** React hosts created so far: MainApplication's (lazy) and every headless one. */
  val reactHostsCreated = AtomicInteger()

  @Volatile var bootReport: String = ""
  @Volatile var reactHostsAtBoot: Int = -1
  @Volatile var bootUptimeMs: Long = 0
  @Volatile var jsBridgeLoadedAtBoot: Boolean = true
  @Volatile var reactNativeLoadedAtBoot: Boolean = true

  /** Called from Application.onCreate right after Rexc started. */
  fun boot() {
    reactHostsAtBoot = reactHostsCreated.get()
    bootUptimeMs = SystemClock.uptimeMillis()
    jsBridgeLoadedAtBoot = dev.improve.rexc.RexcHost.isLibraryLoaded("libexpo-modules-v2")
    reactNativeLoadedAtBoot = dev.improve.rexc.RexcHost.isLibraryLoaded("libreactnative")
    bootReport = RexcSpikeRust.boot()
  }

  val module: RexcSpikeModule
    get() = requireNotNull(RexcAndroidContext.current) { "Rexc has not started" }.instance("RexcSpike") as RexcSpikeModule

  /** What `discoveredExpoModules()` expanded to in the `expo` package: every v2 module class on the classpath. */
  fun discoveredModules(): String = expo.modules.ExpoModulesV2ModuleList().getModules().joinToString(",") { it.simpleName }

  fun rexcModuleNames(): String = requireNotNull(RexcAndroidContext.current).moduleNames.joinToString(",")

  fun rexcConstructions(): Int = SpikeStats.rexcConstructions.get()

  fun plainConstructions(): Int = SpikeStats.plainConstructions.get()

  fun kotlinIdentity(): Int = System.identityHashCode(module)

  fun kotlinNote(): String = module.note

  fun pingObservers(): String = "observed=${module.onPing.isObserved} starts=${module.pingStarts.get()} stops=${module.pingStops.get()}"

  fun hostErrors(): String = HeadlessReactHosts.errors.joinToString(" | ")

  // --- React hosts ------------------------------------------------------------------------------

  private val hosts = LinkedHashMap<String, ReactHost>()

  /** Creates and starts a headless React host; the id its JavaScript runtime reported. */
  fun startHost(application: Application): String {
    val before = SpikeStats.ready.size
    val host = HeadlessReactHosts.create(application)
    check(host.start().waitForCompletion(90, TimeUnit.SECONDS)) { "React host did not start: ${hostErrors()}" }
    val id = SpikeStats.awaitReady(before + 1).getOrNull(before) ?: error("no JS runtime reported ready: ${hostErrors()}")
    synchronized(hosts) { hosts[id] = host }
    return id
  }

  /** `ReactHost.reload`, what the dev menu's Reload calls: a new JavaScript runtime in the same host. */
  fun reloadHost(id: String): String {
    val host = synchronized(hosts) { hosts.remove(id) } ?: error("no host $id")
    val before = SpikeStats.ready.size
    check(host.reload("Rexc spike: reload").waitForCompletion(90, TimeUnit.SECONDS)) { "reload timed out" }
    val newId = SpikeStats.awaitReady(before + 1).getOrNull(before) ?: error("no JS runtime after reload: ${hostErrors()}")
    synchronized(hosts) { hosts[newId] = host }
    return newId
  }

  /** Tears the whole React host down. */
  fun destroyHost(id: String) {
    val host = synchronized(hosts) { hosts.remove(id) } ?: error("no host $id")
    check(host.destroy("Rexc spike: teardown", null).waitForCompletion(90, TimeUnit.SECONDS)) { "destroy timed out" }
  }

  fun destroyAll() {
    synchronized(hosts) { hosts.keys.toList() }.forEach(::destroyHost)
  }

  /** Sends [name] to the JavaScript runtime [id] ('*' for all) through the module's event; its report. */
  fun command(id: String, name: String, arg: String = "", timeoutMs: Long = 30_000): String {
    SpikeStats.reports.remove("$id:$name")
    module.command("$id|$name|$arg")
    return SpikeStats.await("$id:$name", timeoutMs) ?: "timeout"
  }

  /** The report a runtime made for [name] without a new command (e.g. after a broadcast). */
  fun reported(id: String, name: String, timeoutMs: Long = 30_000): String = SpikeStats.await("$id:$name", timeoutMs) ?: "timeout"

  fun broadcast(name: String, arg: String = "") {
    module.command("*|$name|$arg")
  }

  // --- Rust -------------------------------------------------------------------------------------

  fun rustPings(): String = RexcSpikeRust.pings()
  fun rustPing(count: Int): String = RexcSpikeRust.ping(count)
  fun rustNote(): String = RexcSpikeRust.readNote()
  fun rustSetNote(note: String): String = RexcSpikeRust.writeNote(note)
  fun rustIdentity(): String = RexcSpikeRust.identity()
  fun rustEnvironment(): String = RexcSpikeRust.environment()
  fun rustApply(value: Int): String = RexcSpikeRust.applyClosure(value)
  fun rustPulseSubscribe(): String = RexcSpikeRust.pulseSubscribe()
  fun rustPulseUnsubscribe(): String = RexcSpikeRust.pulseUnsubscribe()
  fun pulseObservers(): String = module.pulseObservers()

  /** Kotlin calls the closure-taking member with its own lambda: the third kind of caller. */
  fun kotlinApply(value: Int): Int = module.apply(value) { it - 1 }

  // --- Benchmark (Rust -> Kotlin, Kotlin -> Rust closures) -------------------------------------

  @Suppress("DEPRECATION")
  private fun allocatedBytes(block: () -> Unit): Long {
    Debug.startAllocCounting()
    Debug.resetThreadAllocSize()
    block()
    val bytes = Debug.getThreadAllocSize().toLong()
    Debug.stopAllocCounting()
    return bytes
  }

  /** Lines of `name median min rounds alloc all`, ns per call. */
  fun nativeBench(calls: Int = 500_000, rounds: Int = 7): List<String> {
    RexcSpikeRust.installIntHandler()
    val handler = requireNotNull(module.intHandler)
    var sink = 0L
    val series = listOf<Pair<String, (Int) -> Unit>>(
      "rust->kotlin add(Int,Int)" to { n -> sink += RexcSpikeRust.loop(0, n) },
      "rust->kotlin constructionCount (property get)" to { n -> sink += RexcSpikeRust.loop(3, n) },
      "rust->kotlin greet(String)" to { n -> sink += RexcSpikeRust.loop(1, n) },
      "rust->kotlin centroid(List<Point>)" to { n -> sink += RexcSpikeRust.loop(2, n) },
      "kotlin->rust closure (Int)->Int" to { n -> for (i in 0 until n) sink += handler(i) },
      "floor: static external fun (II)I" to { n -> for (i in 0 until n) sink += RexcSpikeRust.nativeAdd(i, 1) },
    )
    val nanos = series.map { ArrayList<Double>() }
    val bytes = series.map { (_, run) ->
      run(100_000)
      allocatedBytes { run(100_000) }.toDouble() / 100_000
    }
    repeat(rounds) {
      series.forEachIndexed { index, (_, run) ->
        val start = SystemClock.elapsedRealtimeNanos()
        run(calls)
        nanos[index] += (SystemClock.elapsedRealtimeNanos() - start).toDouble() / calls
      }
    }
    return series.mapIndexed { index, (name, _) -> line(name, nanos[index], bytes[index]) } + "sink=$sink"
  }

  fun line(name: String, values: List<Double>, bytesPerCall: Double?): String {
    val sorted = values.sorted()
    val median = if (sorted.size % 2 == 1) sorted[sorted.size / 2] else (sorted[sorted.size / 2 - 1] + sorted[sorted.size / 2]) / 2
    val alloc = bytesPerCall?.let { "%.1f B/call".format(it) } ?: "n/a"
    return "%-48s median %8.1f ns  min %8.1f ns  rounds %d  alloc %s  all %s".format(
      name, median, sorted.first(), sorted.size, alloc, values.joinToString(",") { "%.0f".format(it) },
    )
  }
}
