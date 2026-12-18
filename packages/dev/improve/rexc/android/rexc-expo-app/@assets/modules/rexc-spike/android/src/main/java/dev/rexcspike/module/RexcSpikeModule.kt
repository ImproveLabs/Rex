package dev.rexcspike.module

import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.react.androidContext
import io.github.expo.modules.v2.react.currentActivity
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import dev.improve.rexc.RexcModule

/** Process-wide counters the tests read: how often each module class was constructed, and what JS reported. */
object SpikeStats {
  val rexcConstructions = AtomicInteger()
  val plainConstructions = AtomicInteger()

  /** `report(key, value)` from every JavaScript runtime, in arrival order per key. */
  val reports = ConcurrentHashMap<String, String>()
  private val lock = Object()

  /** The id of every JavaScript runtime that started, in order (`report("ready", id)`). */
  val ready = java.util.concurrent.CopyOnWriteArrayList<String>()

  fun put(key: String, value: String) {
    synchronized(lock) {
      if (key == "ready") ready.add(value) else reports[key] = value
      lock.notifyAll()
    }
  }

  /** Waits up to [timeoutMs] until [count] runtimes have reported ready; their ids. */
  fun awaitReady(count: Int, timeoutMs: Long = 60_000): List<String> {
    val deadline = System.currentTimeMillis() + timeoutMs
    synchronized(lock) {
      while (ready.size < count) {
        val left = deadline - System.currentTimeMillis()
        if (left <= 0) break
        lock.wait(left)
      }
      return ready.toList()
    }
  }

  /** Waits up to [timeoutMs] for [key]; the value, or null. */
  fun await(key: String, timeoutMs: Long = 20_000): String? {
    val deadline = System.currentTimeMillis() + timeoutMs
    synchronized(lock) {
      while (true) {
        reports[key]?.let { return it }
        val left = deadline - System.currentTimeMillis()
        if (left <= 0) return null
        lock.wait(left)
      }
    }
  }
}

/** The spike module's implementation of its Spec, `RexcSpikeSpec`, which rexc-codegen generates from `rust/src/rexc.rs`. */
@RexcModule
class RexcSpikeModule : RexcSpikeSpec() {
  init {
    SpikeStats.rexcConstructions.incrementAndGet()
  }

  // --- Calls both sides make ---------------------------------------------------------------------

  override fun add(a: Int, b: Int): Int = a + b

  override fun greet(name: String): String = "Hello, $name"

  override fun centroid(points: List<Point>): Point =
    Point(points.sumOf { it.x } / points.size, points.sumOf { it.y } / points.size)

  override var note: String = "unset"

  override val constructionCount: Int
    get() = SpikeStats.rexcConstructions.get()

  override fun identity(): Int = System.identityHashCode(this)

  override fun environment(): String =
    "package=${androidContext.packageName} activity=${currentActivity?.javaClass?.simpleName ?: "none"} " +
      "context=${if (context is dev.improve.rexc.RexcAndroidContext) "RexcAndroidContext" else "other"}"

  // --- Events ------------------------------------------------------------------------------------

  val pingStarts = AtomicInteger()
  val pingStops = AtomicInteger()

  override fun onPingObserved() {
    pingStarts.incrementAndGet()
  }

  override fun onPingUnobserved() {
    pingStops.incrementAndGet()
  }

  override fun emitPing(count: Int, source: String) {
    onPing(Ping(count, source))
  }

  val pulseStarts = AtomicInteger()
  val pulseStops = AtomicInteger()

  override fun onPulseObserved() {
    pulseStarts.incrementAndGet()
  }

  override fun onPulseUnobserved() {
    pulseStops.incrementAndGet()
  }

  override fun emitPulse(n: Int) {
    onPulse(n)
  }

  override fun pulseObservers(): String =
    "observed=${onPulse.isObserved} starts=${pulseStarts.get()} stops=${pulseStops.get()}"

  fun command(text: String) = onCommand(text)

  // --- A closure-taking member: a JavaScript function or a Rust closure --------------------------

  override fun apply(value: Int, transform: RexcCallback_Int_To_Int_8480b96b47989035): Int = transform(value)

  @Volatile
  var intHandler: RexcCallback_Int_To_Int_8480b96b47989035? = null

  override fun installIntHandler(handler: RexcCallback_Int_To_Int_8480b96b47989035) {
    intHandler = handler
  }

  // --- JavaScript only ---------------------------------------------------------------------------

  /** `@JS`: JavaScript reports results to the tests here; Rust's bindings have no such member. */
  @JS
  fun report(key: String, value: String) {
    SpikeStats.put(key, value)
  }
}
