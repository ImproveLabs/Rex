package dev.rexspike.module

import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.react.androidContext
import io.github.expo.modules.v2.react.currentActivity
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import dev.improve.rex.Rex
import dev.improve.rex.RexModule

@Record
data class Point(val x: Double, val y: Double)

@Record
data class Ping(val count: Int, val source: String)

/** Process-wide counters the tests read: how often each module class was constructed, and what JS reported. */
object SpikeStats {
  val rexConstructions = AtomicInteger()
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

/**
 * The Rex module of the spike app: a class (not an object), created once by Rex in
 * `Application.onCreate`, called by Rust before any React host exists and then by every React host.
 */
@RexModule(name = "RexSpike")
class RexSpikeModule : Module() {
  init {
    SpikeStats.rexConstructions.incrementAndGet()
  }

  // --- Calls both sides make ---------------------------------------------------------------------

  @Rex
  fun add(a: Int, b: Int): Int = a + b

  @Rex
  fun greet(name: String): String = "Hello, $name"

  @Rex
  fun centroid(points: List<Point>): Point =
    Point(points.sumOf { it.x } / points.size, points.sumOf { it.y } / points.size)

  /** State set from one side and read from the other: identity of the instance. */
  @Rex
  var note: String = "unset"

  @Rex
  val constructionCount: Int
    get() = SpikeStats.rexConstructions.get()

  @Rex
  fun identity(): Int = System.identityHashCode(this)

  /** `androidContext` and `currentActivity`, from whatever context this instance is bound to. */
  @Rex
  fun environment(): String =
    "package=${androidContext.packageName} activity=${currentActivity?.javaClass?.simpleName ?: "none"} " +
      "context=${if (context is dev.improve.rex.RexAndroidContext) "RexAndroidContext" else "other"}"

  // --- Events ------------------------------------------------------------------------------------

  val pingStarts = AtomicInteger()
  val pingStops = AtomicInteger()

  @Event
  val onPing = event<Ping>(
    onStartObserving = { pingStarts.incrementAndGet() },
    onStopObserving = { pingStops.incrementAndGet() },
  )

  @Rex
  fun emitPing(count: Int, source: String) {
    onPing(Ping(count, source))
  }

  val pulseStarts = AtomicInteger()
  val pulseStops = AtomicInteger()

  /** Only for the listener-count orders: nothing else subscribes to it. */
  @Event
  val onPulse = event<Int>(
    onStartObserving = { pulseStarts.incrementAndGet() },
    onStopObserving = { pulseStops.incrementAndGet() },
  )

  @Rex
  fun emitPulse(n: Int) {
    onPulse(n)
  }

  @Rex
  fun pulseObservers(): String =
    "observed=${onPulse.isObserved} starts=${pulseStarts.get()} stops=${pulseStops.get()}"

  /** The tests' channel to every JavaScript runtime: each acts only on commands addressed to it. */
  @Event
  val onCommand = event<String>()

  fun command(text: String) = onCommand(text)

  // --- A closure-taking member: a JavaScript function or a Rust closure --------------------------

  @Rex
  fun apply(value: Int, transform: (Int) -> Int): Int = transform(value)

  /** Kept for the Kotlin-to-Rust closure benchmark. */
  @Volatile
  var intHandler: ((Int) -> Int)? = null

  @Rex
  fun installIntHandler(handler: (Int) -> Int) {
    intHandler = handler
  }

  // --- JavaScript only ---------------------------------------------------------------------------

  /** `@JS`: JavaScript reports results to the tests here; Rust's bindings have no such member. */
  @JS
  fun report(key: String, value: String) {
    SpikeStats.put(key, value)
  }
}
