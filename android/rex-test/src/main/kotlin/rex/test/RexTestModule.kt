package rex.test

import io.github.expo.modules.v2.Enumerable
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.JavaScriptThrowable
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.Tag
import io.github.expo.modules.v2.Union
import io.github.expo.modules.v2.jsi.JavaScriptValue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicInteger
import io.github.expo.modules.v2.async.Promise
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.withTimeoutOrNull
import dev.improve.rex.RexCallException
import kotlinx.coroutines.delay
import io.github.expo.modules.v2.module
import rex.extra.ClipboardModule
import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import dev.improve.rex.RexSharedRef
import io.github.expo.modules.v2.SharedRef
import java.lang.ref.WeakReference

@Record
data class Point(val x: Double, val y: Double)

@Record
data class Tick(val count: Int, val label: String, val at: Point?)

@Record
data class KeyEvent(val code: Int, val name: String)

@Record
class Blob(val name: String, val data: ByteArray)

enum class Mode(val value: String) : Enumerable {
  FAST("fast"),
  SLOW("slow"),
}

@Union
sealed interface Target {
  @JvmInline
  value class Index(val value: Int) : Target

  @Record
  data class At(val x: Double, val y: Double) : Target

  @Tag("none")
  data object Nowhere : Target
}

class RexTestError(override val code: String, message: String) : JavaScriptThrowable(message)

/** A plain object a module hands Rust by reference (`SharedRef<Token>`): nothing Rex or Expo knows. */
class Token(val name: String) {
  override fun toString(): String = "Token($name)"
}

/**
 * The spike's module: one class, written once, that JavaScript (through Expo's unchanged JSI path)
 * and Rust (through the Rex C ABI) both call - on the one instance Rex created.
 */
@RexModule(name = "RexTest")
class RexTestModule : Module() {
  val starts = AtomicInteger()
  val stops = AtomicInteger()

  /** Counted down when [hang]'s coroutine is cancelled: Rust dropped its future. */
  @Volatile
  var hangCancelled = CountDownLatch(1)

  @Event
  val onTick = event<Tick>(
    onStartObserving = { starts.incrementAndGet() },
    onStopObserving = { stops.incrementAndGet() },
  )

  // --- Synchronous: primitives in JNI slots ---------------------------------------------------

  @Rex
  fun add(a: Int, b: Int): Int = a + b

  @Rex
  fun scale(x: Double, by: Double): Double = x * by

  @Rex
  fun isEven(n: Long): Boolean = n % 2 == 0L

  // --- Strings and nullables: the buffer in, a slot (String) or the buffer out ------------------

  @Rex
  fun greet(name: String): String = "Hello, $name"

  @Rex
  fun maybeGreet(name: String?): String? = name?.let { "Hi, $it" }

  // --- Records, lists, enums and unions: the buffer --------------------------------------------

  @Rex
  fun centroid(points: List<Point>): Point =
    Point(points.sumOf { it.x } / points.size, points.sumOf { it.y } / points.size)

  @Rex
  fun describe(mode: Mode, target: Target): String = when (target) {
    is Target.Index -> "${mode.value}:#${target.value}"
    is Target.At -> "${mode.value}:(${target.x},${target.y})"
    Target.Nowhere -> "${mode.value}:none"
  }

  @Rex
  fun pick(index: Int): Target = when {
    index < 0 -> Target.Nowhere
    index % 2 == 0 -> Target.Index(index)
    else -> Target.At(index.toDouble(), -index.toDouble())
  }

  // --- Properties -------------------------------------------------------------------------------

  @Rex
  var counter: Int = 0

  @Rex
  val title: String
    get() = "Rex"

  // --- Async: suspend functions -----------------------------------------------------------------

  @Rex
  suspend fun doubleLater(x: Int, delayMs: Long): Int {
    delay(delayMs)
    return x * 2
  }

  @Rex
  suspend fun fail(code: String): Int {
    delay(1)
    throw RexTestError(code, "failed with $code")
  }

  @Rex
  suspend fun hang(): Int {
    try {
      awaitCancellation()
    } finally {
      hangCancelled.countDown()
    }
  }

  // --- Async: Promise results and async closures ------------------------------------------------

  /** A `Promise` result, settled later on another thread: Rust awaits it like a suspend member. */
  @Rex
  fun tripleLater(x: Int, delayMs: Long): Promise<Int> = Promise { resolve, reject ->
    Thread {
      Thread.sleep(delayMs)
      if (x < 0) reject(RexTestError("E_NEGATIVE", "negative $x")) else resolve(x * 3)
    }.start()
  }

  /**
   * Awaits [f] (a JavaScript async function or a Rust async closure) and says how it ended. With
   * [timeoutMs], Kotlin gives up first: the coroutine is cancelled, and so is a Rust future.
   */
  @Rex
  suspend fun awaitClosure(f: suspend (Int) -> Int, x: Int, timeoutMs: Long): String = try {
    val value = if (timeoutMs > 0) withTimeoutOrNull(timeoutMs) { f(x) } else f(x)
    value?.toString() ?: "timeout"
  } catch (e: RexCallException) {
    "error ${e.code}: ${e.message}"
  } catch (e: CancellationException) {
    "cancelled: ${e.message}"
  }

  /** Hands the promise [f] returns straight back: to Rust, a future of the closure's future. */
  @Rex
  fun relay(f: (Int) -> Promise<Int>, x: Int): Promise<Int> = f(x)

  /** Keeps a suspend lambda to call later, as a long-lived handler would. */
  var asyncHandler: (suspend (Int) -> Int)? = null

  @Rex
  fun onAsync(handler: suspend (Int) -> Int) {
    asyncHandler = handler
  }

  @Rex
  suspend fun callAsyncHandler(x: Int): String = awaitClosure(checkNotNull(asyncHandler), x, 0)

  /** Large values through closures: [text] goes to [f] as its argument, and [f]'s result comes back. */
  @Rex
  suspend fun awaitText(f: suspend (String) -> String, text: String): Int = f(text).length

  @Rex
  fun textLength(f: (String) -> Int, text: String): Int = f(text)

  // --- Primitive arrays as top-level arguments ----------------------------------------------------

  @Rex
  fun sumInts(values: IntArray): Long = values.fold(0L) { sum, v -> sum + v }

  @Rex
  fun sumLongs(values: LongArray): Long = values.sum()

  @Rex
  fun sumFloats(values: FloatArray): Double = values.fold(0.0) { sum, v -> sum + v }

  @Rex
  fun sumDoubles(values: DoubleArray): Double = values.sum()

  @Rex
  fun countTrue(values: BooleanArray): Int = values.count { it }

  /** Mixed: an array between a buffered argument and a scalar. */
  @Rex
  fun scaleAll(label: String, values: DoubleArray, factor: Int): String = "$label:" + values.joinToString(",") { (it * factor).toString() }

  // --- Events -----------------------------------------------------------------------------------

  @Rex
  fun emitTick(count: Int) {
    onTick(Tick(count, "tick $count", if (count % 2 == 0) Point(count.toDouble(), 0.0) else null))
  }

  /** Buffered in and out, and emits while the call holds the buffer: the reentrancy case. */
  @Rex
  fun echoTick(tick: Tick): Tick {
    onTick(tick)
    return tick.copy(label = tick.label + " echoed")
  }

  @Rex
  fun threadName(): String = Thread.currentThread().name

  /** Module-to-module access through the Rex-owned context: another Gradle project's module. */
  @Rex
  fun clipboardText(): String? = context.module<ClipboardModule>()?.read()

  // --- Function-typed parameters: a JavaScript function, or a Rust closure (the same lambda type) ----

  @Volatile
  var keyHandler: ((KeyEvent) -> Boolean)? = null

  /** Stores the handler, as a real `onKey` would; it is invoked later, from any thread. */
  // --- Bytes, string maps, and values over the 256 KiB buffer -----------------------------------

  @Rex
  fun checksum(bytes: ByteArray): Long = bytes.fold(0L) { sum, byte -> sum + (byte.toInt() and 0xff) }

  @Rex
  fun reversedBytes(bytes: ByteArray): ByteArray = bytes.reversedArray()

  @Rex
  fun blobSize(blob: Blob): Int = blob.data.size

  @Rex
  fun makeBlob(name: String, size: Int): Blob = Blob(name, ByteArray(size) { it.toByte() })

  @Rex
  fun totals(scores: Map<String, List<Int>>): Map<String, Int> = scores.mapValues { it.value.sum() }

  @Rex
  fun pointCount(points: List<Point>, label: String): String = "$label:${points.size}:${points.lastOrNull()?.x}"

  @Rex
  fun manyPoints(count: Int): List<Point> = List(count) { Point(it.toDouble(), -it.toDouble()) }

  @Rex
  fun onKey(handler: (KeyEvent) -> Boolean) {
    keyHandler = handler
  }

  /** A Kotlin-initiated call that needs the answer now: inline on this thread. */
  @Rex
  fun pressKey(code: Int): Boolean = keyHandler?.invoke(KeyEvent(code, "key $code")) ?: false

  /** The stored handler, called from a new thread: the answer, or the error code it threw. */
  @Rex
  fun pressKeyOnThread(code: Int): String {
    var outcome = ""
    val thread = Thread({
      outcome = runCatching { keyHandler?.invoke(KeyEvent(code, "key $code")).toString() }
        .getOrElse { (it as? JavaScriptThrowable)?.code ?: it.toString() }
    }, "rex-key-thread")
    thread.start()
    thread.join()
    return outcome
  }

  @Rex
  fun forgetKeyHandler() {
    keyHandler = null
  }

  @Volatile
  var intHandler: ((Int) -> Int)? = null

  /** A primitive lambda, stored for the benchmark. */
  @Rex
  fun onInt(handler: (Int) -> Int) {
    intHandler = handler
  }

  @Volatile
  var primitiveHandler: IntToInt? = null

  /** A primitive `fun interface`, stored for the benchmark: its calls box nothing. */
  @Rex
  fun onPrimitive(handler: IntToInt) {
    primitiveHandler = handler
  }

  @Volatile
  var actionHandler: Action? = null

  /** A `fun interface` with nothing in and nothing out, stored for the benchmark. */
  @Rex
  fun onAction(handler: Action) {
    actionHandler = handler
  }

  @Volatile
  var readyHandler: Ready? = null

  /** A `fun interface` with nothing in and a `Boolean` out, stored for the benchmark. */
  @Rex
  fun onReady(handler: Ready) {
    readyHandler = handler
  }

  /** Calls the stored primitive handler, as [pressKey] calls the key handler: -1 when there is none. */
  @Rex
  fun pressPrimitive(code: Int): Int = primitiveHandler?.invoke(code) ?: -1

  /** Calls a primitive `fun interface` twice, and each of the other shapes once: the slot path, both ways. */
  @Rex
  fun primitives(f: IntToInt, mix: Mix, action: Action, floatOf: FloatOf, test: Test): String {
    action.run()
    return listOf(
      f.invoke(f.invoke(-21)),
      mix.invoke(-3, Long.MIN_VALUE + 1, -1.5f, 2.25, true),
      floatOf.of(-(1L shl 40)),
      test.test(-0.0),
      test.test(Double.NaN),
    ).joinToString(" ")
  }

  /** Calls [f] twice: a primitive in and out. */
  @Rex
  fun twice(f: (Int) -> Int, x: Int): Int = f(f(x))

  /**
   * Buffered in and out around a closure that may call back into this module with buffered calls of
   * its own: the nested-buffer case.
   */
  @Rex
  fun mapPoints(points: List<Point>, transform: (Point) -> Point): List<Point> = points.map(transform)

  /** A closure taking two arguments and returning nothing. */
  @Rex
  fun each(labels: List<String>, visit: (Int, String) -> Unit): Int {
    labels.forEachIndexed { index, label -> visit(index, label) }
    return labels.size
  }

  /** A closure of eight arguments, the most a lambda parameter takes, of several kinds. */
  @Rex
  fun spread(join: (Int, Long, Double, Boolean, String, Float, List<Int>, Point) -> String): String =
    join(1, 2L, 3.5, true, "five", 6.5f, listOf(7), Point(8.0, 9.0))

  // --- JavaScript-only: a JSI handle, so it stays @JS; it still runs on the same instance --------

  @JS
  fun kindOf(value: JavaScriptValue): String = "${value.kind()}:counter=$counter"

  @JS
  fun bump(): Int = ++counter

  // Capabilities a consumer needs that had no test (CoexistenceTest): a union and a ByteArray through a closure, and
  // blocking calls on one instance from two threads at once.

  @Rex
  fun mapTarget(target: Target, transform: (Target) -> Target): Target = transform(target)

  @Rex
  fun mapBytes(bytes: ByteArray, transform: (ByteArray) -> ByteArray): ByteArray = transform(bytes)

  /** Throws a coded error synchronously: Rust gets [code] as the error's code. */
  @Rex
  fun failNow(code: String): Int = throw RexTestError(code, "failed now with $code")

  /** Throws an exception with no code: Rust gets its class name as the code. */
  @Rex
  fun failPlain(message: String): Int = throw IllegalStateException(message)

  // --- Platform objects: SharedRef<T> in either direction (SharedRefTest; DESIGN.md, "Platform objects") ---------

  @Event
  val onToken = event<SharedRef<Token>>()

  /** The last token [makeToken] made, weakly: whether Rust's reference keeps it alive. */
  @Volatile
  var lastToken: WeakReference<Token>? = null

  @Rex
  fun makeToken(name: String): SharedRef<Token> = RexSharedRef(Token(name).also { lastToken = WeakReference(it) })

  /** [makeToken] as an async result, after a suspension: the handle is lent until Rust has decoded the result. */
  @Rex
  suspend fun tokenLater(name: String): SharedRef<Token> {
    kotlinx.coroutines.yield()
    return makeToken(name)
  }

  @Rex
  fun maybeToken(name: String?): SharedRef<Token>? = name?.let { RexSharedRef(Token(it)) }

  @Rex
  fun tokenName(token: SharedRef<Token>?): String = token?.ref?.name ?: "none"

  @Rex
  fun withToken(name: String, use: (SharedRef<Token>) -> String): String = use(RexSharedRef(Token(name)))

  @Rex
  fun fromClosure(make: () -> SharedRef<Any>?): String = make()?.ref?.let { "${it.javaClass.simpleName}:$it" } ?: "null"

  @Rex
  fun emitToken(name: String) {
    onToken(RexSharedRef(Token(name)))
  }

  @Volatile
  private var held: SharedRef<Any>? = null

  @Rex
  fun hold(value: SharedRef<Any>?) {
    held = value
  }

  @Rex
  fun held(): SharedRef<Any>? = held

  @Rex
  fun describeObject(value: SharedRef<Any>): String = "${value.ref.javaClass.simpleName}:${value.ref}"

  @Rex
  var currentToken: SharedRef<Token>? = null

  private val inside = AtomicInteger()
  private val peak = AtomicInteger()

  /** Blocks its thread for [ms]; returns the most calls of it that were running at once so far. */
  @Rex
  fun blockFor(ms: Int): Int {
    peak.accumulateAndGet(inside.incrementAndGet(), ::maxOf)
    try {
      Thread.sleep(ms.toLong())
    } finally {
      inside.decrementAndGet()
    }
    return peak.get()
  }
}
