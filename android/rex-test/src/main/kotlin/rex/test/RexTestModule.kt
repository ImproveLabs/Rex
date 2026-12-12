package rex.test

import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.JavaScriptThrowable
import io.github.expo.modules.v2.jsi.JavaScriptValue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.withTimeoutOrNull
import dev.improve.rex.RexCallException
import kotlinx.coroutines.delay
import io.github.expo.modules.v2.module
import rex.extra.ClipboardModule
import dev.improve.rex.RexModule
import dev.improve.rex.RexSharedRef
import io.github.expo.modules.v2.SharedRef
import java.lang.ref.WeakReference

class RexTestError(override val code: String, message: String) : JavaScriptThrowable(message)

/** A plain object a module hands Rust by reference (`SharedRef<Token>`): nothing Rex or Expo knows. */
class Token(val name: String) {
  override fun toString(): String = "Token($name)"
}

/**
 * The spike's module: one class, written once, that JavaScript (through Expo's unchanged JSI path)
 * and Rust (through the Rex C ABI) both call - on the one instance Rex created.
 */
@RexModule
class RexTestModule : RexTestSpec() {
  val starts = AtomicInteger()
  val stops = AtomicInteger()

  /** Counted down when [hang]'s coroutine is cancelled: Rust dropped its future. */
  @Volatile
  var hangCancelled = CountDownLatch(1)

  override fun onTickObserved() {
    starts.incrementAndGet()
  }

  override fun onTickUnobserved() {
    stops.incrementAndGet()
  }

  // --- Synchronous: primitives in JNI slots ---------------------------------------------------

  override fun add(a: Int, b: Int): Int = a + b

  override fun scale(x: Double, by: Double): Double = x * by

  override fun isEven(n: Long): Boolean = n % 2 == 0L

  // --- Strings and nullables: the buffer in, a slot (String) or the buffer out ------------------

  override fun greet(name: String): String = "Hello, $name"

  override fun maybeGreet(name: String?): String? = name?.let { "Hi, $it" }

  // --- Records, lists, enums and unions: the buffer --------------------------------------------

  override fun centroid(points: List<Point>): Point =
    Point(points.sumOf { it.x } / points.size, points.sumOf { it.y } / points.size)

  override fun describe(mode: Mode, target: Target): String = when (target) {
    is Target.Index -> "${mode.value}:#${target.value}"
    is Target.At -> "${mode.value}:(${target.x},${target.y})"
    Target.None -> "${mode.value}:none"
  }

  override fun pick(index: Int): Target = when {
    index < 0 -> Target.None
    index % 2 == 0 -> Target.Index(index)
    else -> Target.At(index.toDouble(), -index.toDouble())
  }

  // --- Properties -------------------------------------------------------------------------------

  override var counter: Int = 0

  override val title: String
    get() = "Rex"

  // --- Async: suspend functions -----------------------------------------------------------------

  override suspend fun doubleLater(x: Int, delayMs: Long): Int {
    delay(delayMs)
    return x * 2
  }

  override suspend fun fail(code: String): Int {
    delay(1)
    throw RexTestError(code, "failed with $code")
  }

  override suspend fun hang(): Int {
    try {
      awaitCancellation()
    } finally {
      hangCancelled.countDown()
    }
  }

  // --- Async: Promise results and async closures ------------------------------------------------

  override suspend fun tripleLater(x: Int, delayMs: Long): Int {
    delay(delayMs)
    if (x < 0) throw RexTestError("E_NEGATIVE", "negative $x")
    return x * 3
  }

  override suspend fun awaitClosure(f: RexTestAwaitClosureF, x: Int, timeoutMs: Long): String = try {
    val value = if (timeoutMs > 0) withTimeoutOrNull(timeoutMs) { f(x) } else f(x)
    value?.toString() ?: "timeout"
  } catch (e: RexCallException) {
    "error ${e.code}: ${e.message}"
  } catch (e: CancellationException) {
    "cancelled: ${e.message}"
  }

  override suspend fun relay(f: RexTestAwaitClosureF, x: Int): Int = f(x)

  /** Keeps a suspend lambda to call later, as a long-lived handler would. */
  var asyncHandler: RexTestAwaitClosureF? = null

  override fun onAsync(handler: RexTestAwaitClosureF) {
    asyncHandler = handler
  }

  override suspend fun callAsyncHandler(x: Int): String = awaitClosure(checkNotNull(asyncHandler), x, 0)

  override suspend fun awaitText(f: RexTestAwaitTextF, text: String): Int = f(text).length

  override fun textLength(f: RexTestTextLengthF, text: String): Int = f(text)

  // --- Primitive arrays as top-level arguments ----------------------------------------------------

  override fun sumInts(values: IntArray): Long = values.fold(0L) { sum, v -> sum + v }

  override fun sumLongs(values: LongArray): Long = values.sum()

  override fun sumFloats(values: FloatArray): Double = values.fold(0.0) { sum, v -> sum + v }

  override fun sumDoubles(values: DoubleArray): Double = values.sum()

  override fun countTrue(values: BooleanArray): Int = values.count { it }

  override fun scaleAll(label: String, values: DoubleArray, factor: Int): String = "$label:" + values.joinToString(",") { (it * factor).toString() }

  // --- Events -----------------------------------------------------------------------------------

  override fun emitTick(count: Int) {
    onTick(Tick(count, "tick $count", if (count % 2 == 0) Point(count.toDouble(), 0.0) else null))
  }

  override fun echoTick(tick: Tick): Tick {
    onTick(tick)
    return tick.copy(label = tick.label + " echoed")
  }

  override fun threadName(): String = Thread.currentThread().name

  override fun clipboardText(): String? = context.module<ClipboardModule>()?.read()

  // --- Function-typed parameters: a JavaScript function, or a Rust closure (the same lambda type) ----

  @Volatile
  var keyHandler: RexTestOnKeyHandler? = null

  /** Stores the handler, as a real `onKey` would; it is invoked later, from any thread. */
  // --- Bytes, string maps, and values over the 256 KiB buffer -----------------------------------

  override fun checksum(bytes: ByteArray): Long = bytes.fold(0L) { sum, byte -> sum + (byte.toInt() and 0xff) }

  override fun reversedBytes(bytes: ByteArray): ByteArray = bytes.reversedArray()

  override fun blobSize(blob: Blob): Int = blob.data.size

  override fun makeBlob(name: String, size: Int): Blob = Blob(name, ByteArray(size) { it.toByte() })

  override fun totals(scores: Map<String, List<Int>>): Map<String, Int> = scores.mapValues { it.value.sum() }

  override fun pointCount(points: List<Point>, label: String): String = "$label:${points.size}:${points.lastOrNull()?.x}"

  override fun manyPoints(count: Int): List<Point> = List(count) { Point(it.toDouble(), -it.toDouble()) }

  override fun onKey(handler: RexTestOnKeyHandler) {
    keyHandler = handler
  }

  override fun pressKey(code: Int): Boolean = keyHandler?.invoke(KeyEvent(code, "key $code")) ?: false

  override fun pressKeyOnThread(code: Int): String {
    var outcome = ""
    val thread = Thread({
      outcome = runCatching { keyHandler?.invoke(KeyEvent(code, "key $code")).toString() }
        .getOrElse { (it as? JavaScriptThrowable)?.code ?: it.toString() }
    }, "rex-key-thread")
    thread.start()
    thread.join()
    return outcome
  }

  override fun forgetKeyHandler() {
    keyHandler = null
  }

  @Volatile
  var intHandler: RexTestOnIntHandler? = null

  override fun onInt(handler: RexTestOnIntHandler) {
    intHandler = handler
  }

  @Volatile
  var primitiveHandler: RexTestOnIntHandler? = null

  override fun onPrimitive(handler: RexTestOnIntHandler) {
    primitiveHandler = handler
  }

  @Volatile
  var actionHandler: RexTestOnActionHandler? = null

  override fun onAction(handler: RexTestOnActionHandler) {
    actionHandler = handler
  }

  @Volatile
  var readyHandler: RexTestOnReadyHandler? = null

  override fun onReady(handler: RexTestOnReadyHandler) {
    readyHandler = handler
  }

  override fun pressPrimitive(code: Int): Int = primitiveHandler?.invoke(code) ?: -1

  override fun primitives(
    f: RexTestOnIntHandler,
    mix: RexTestPrimitivesMix,
    action: RexTestOnActionHandler,
    floatOf: RexTestPrimitivesFloatOf,
    test: RexTestPrimitivesTest,
  ): String {
    action()
    return listOf(
      f.invoke(f.invoke(-21)),
      mix.invoke(-3, Long.MIN_VALUE + 1, -1.5f, 2.25, true),
      floatOf(-(1L shl 40)),
      test(-0.0),
      test(Double.NaN),
    ).joinToString(" ")
  }

  override fun twice(f: RexTestOnIntHandler, x: Int): Int = f(f(x))

  override fun mapPoints(points: List<Point>, transform: RexTestMapPointsTransform): List<Point> = points.map { transform(it) }

  override fun each(labels: List<String>, visit: RexTestEachVisit): Int {
    labels.forEachIndexed { index, label -> visit(index, label) }
    return labels.size
  }

  override fun spread(join: RexTestSpreadJoin): String =
    join(1, 2L, 3.5, true, "five", 6.5f, listOf(7), Point(8.0, 9.0))

  // --- JavaScript-only: a JSI handle, so it stays @JS; it still runs on the same instance --------

  @JS
  fun kindOf(value: JavaScriptValue): String = "${value.kind()}:counter=$counter"

  @JS
  fun bump(): Int = ++counter

  // Capabilities a consumer needs that had no test (CoexistenceTest): a union and a ByteArray through a closure, and
  // blocking calls on one instance from two threads at once.

  override fun mapTarget(target: Target, transform: RexTestMapTargetTransform): Target = transform(target)

  override fun mapBytes(bytes: ByteArray, transform: RexTestMapBytesTransform): ByteArray = transform(bytes)

  override fun failNow(code: String): Int = throw RexTestError(code, "failed now with $code")

  override fun failPlain(message: String): Int = throw IllegalStateException(message)

  // --- Platform objects: SharedRef<T> in either direction (SharedRefTest; DESIGN.md, "Platform objects") ---------

  /** The last token [makeToken] made, weakly: whether Rust's reference keeps it alive. */
  @Volatile
  var lastToken: WeakReference<Token>? = null

  override fun makeToken(name: String): SharedRef<Token> = RexSharedRef(Token(name).also { lastToken = WeakReference(it) })

  override suspend fun tokenLater(name: String): SharedRef<Token> {
    kotlinx.coroutines.yield()
    return makeToken(name)
  }

  override fun maybeToken(name: String?): SharedRef<Token>? = name?.let { RexSharedRef(Token(it)) }

  override fun tokenName(token: SharedRef<Token>?): String = token?.ref?.name ?: "none"

  override fun withToken(name: String, use: RexTestWithTokenUse): String = use(RexSharedRef(Token(name)))

  override fun fromClosure(make: RexTestFromClosureMake): String = make()?.ref?.let { "${it.javaClass.simpleName}:$it" } ?: "null"

  override fun emitToken(name: String) {
    onToken(RexSharedRef(Token(name)))
  }

  @Volatile
  private var held: SharedRef<Any>? = null

  override fun hold(value: SharedRef<Any>?) {
    held = value
  }

  override fun held(): SharedRef<Any>? = held

  override fun describeObject(value: SharedRef<Any>): String = "${value.ref.javaClass.simpleName}:${value.ref}"

  override var currentToken: SharedRef<Token>? = null

  private val inside = AtomicInteger()
  private val peak = AtomicInteger()

  override fun blockFor(ms: Int): Int {
    peak.accumulateAndGet(inside.incrementAndGet(), ::maxOf)
    try {
      Thread.sleep(ms.toLong())
    } finally {
      inside.decrementAndGet()
    }
    return peak.get()
  }
}
