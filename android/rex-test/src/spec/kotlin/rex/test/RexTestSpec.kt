// Written by hand in the form rex-codegen generates (REX.md, Appendix A), until it generates this file.
package rex.test

import dev.improve.rex.Rex
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.SharedRef
import io.github.expo.modules.v2.async.Promise

@RexSpec(name = "RexTest")
abstract class RexTestSpec : Module() {
  @Event @RexPin(fingerprint = "209b22071e999b1c")
  val onTick = event<Tick>(onStartObserving = ::onTickObserved, onStopObserving = ::onTickUnobserved)
  protected open fun onTickObserved() {}
  protected open fun onTickUnobserved() {}

  @Rex @RexPin(fingerprint = "52b26b5978e441b0", shape = "(II)I")
  abstract fun add(a: Int, b: Int): Int

  @Rex @RexPin(fingerprint = "4b037871b43a8789", shape = "(DD)D")
  abstract fun scale(x: Double, by: Double): Double

  @Rex @RexPin(fingerprint = "bc32822ea79e4da6", shape = "(J)Z")
  abstract fun isEven(n: Long): Boolean

  @Rex @RexPin(fingerprint = "a3ccacfd4996e9c7", shape = "(b)S")
  abstract fun greet(name: String): String

  @Rex @RexPin(fingerprint = "8de2ab711aea3a91", shape = "(b)S")
  abstract fun maybeGreet(name: String?): String?

  @Rex @RexPin(fingerprint = "863c7cb4b20d2d56", shape = "(b)b")
  abstract fun centroid(points: List<Point>): Point

  @Rex @RexPin(fingerprint = "b24db9e46b34ed5a", shape = "(bb)S")
  abstract fun describe(mode: Mode, target: Target): String

  @Rex @RexPin(fingerprint = "9e323179a0c03ef0", shape = "(I)b")
  abstract fun pick(index: Int): Target

  @Rex @get:RexPin(fingerprint = "b6b685a084509a00", shape = "()I") @set:RexPin(fingerprint = "a2cf72fd08dcde78", shape = "(I)V")
  abstract var counter: Int

  @Rex @get:RexPin(fingerprint = "1e5c2dbfbeb5543c", shape = "()S")
  abstract val title: String

  @Rex @RexPin(fingerprint = "d76d826379d80c2c", shape = "a(IJ)b")
  abstract suspend fun doubleLater(x: Int, delayMs: Long): Int

  @Rex @RexPin(fingerprint = "857b94a483db6e11", shape = "a(b)b")
  abstract suspend fun fail(code: String): Int

  @Rex @RexPin(fingerprint = "7f98a274462576e6", shape = "a()b")
  abstract suspend fun hang(): Int

  /** A `Promise` result, settled later on another thread: Rust awaits it like a suspend member. */
  @Rex @RexPin(fingerprint = "d76d826379d80c2c", shape = "a(IJ)b")
  abstract fun tripleLater(x: Int, delayMs: Long): Promise<Int>

  /**
   * Awaits [f] (a JavaScript async function or a Rust async closure) and says how it ended. With
   * [timeoutMs], Kotlin gives up first: the coroutine is cancelled, and so is a Rust future.
   */
  @Rex @RexPin(fingerprint = "d804e365e360ea60", shape = "a(fIJ)b")
  abstract suspend fun awaitClosure(f: suspend (Int) -> Int, x: Int, timeoutMs: Long): String

  /** Hands the promise [f] returns straight back: to Rust, a future of the closure's future. */
  @Rex @RexPin(fingerprint = "0d743c7dd87216db", shape = "a(fI)b")
  abstract fun relay(f: (Int) -> Promise<Int>, x: Int): Promise<Int>

  @Rex @RexPin(fingerprint = "d34a829130970432", shape = "(f)V")
  abstract fun onAsync(handler: suspend (Int) -> Int)

  @Rex @RexPin(fingerprint = "7fb46a9b12c041e6", shape = "a(I)b")
  abstract suspend fun callAsyncHandler(x: Int): String

  /** Large values through closures: [text] goes to [f] as its argument, and [f]'s result comes back. */
  @Rex @RexPin(fingerprint = "4b308a8a1269520f", shape = "a(fb)b")
  abstract suspend fun awaitText(f: suspend (String) -> String, text: String): Int

  @Rex @RexPin(fingerprint = "46e61b7bda226e4d", shape = "(fb)I")
  abstract fun textLength(f: (String) -> Int, text: String): Int

  @Rex @RexPin(fingerprint = "76420a18229d3b70", shape = "(N)J")
  abstract fun sumInts(values: IntArray): Long

  @Rex @RexPin(fingerprint = "831485a7f107aba8", shape = "(G)J")
  abstract fun sumLongs(values: LongArray): Long

  @Rex @RexPin(fingerprint = "922da48be52e278e", shape = "(R)D")
  abstract fun sumFloats(values: FloatArray): Double

  @Rex @RexPin(fingerprint = "ce9894e6c42c1c80", shape = "(U)D")
  abstract fun sumDoubles(values: DoubleArray): Double

  @Rex @RexPin(fingerprint = "dc0681bd769dbd6e", shape = "(O)I")
  abstract fun countTrue(values: BooleanArray): Int

  /** Mixed: an array between a buffered argument and a scalar. */
  @Rex @RexPin(fingerprint = "a23c74a60be88b54", shape = "(bUI)S")
  abstract fun scaleAll(label: String, values: DoubleArray, factor: Int): String

  @Rex @RexPin(fingerprint = "a2cf72fd08dcde78", shape = "(I)V")
  abstract fun emitTick(count: Int)

  /** Buffered in and out, and emits while the call holds the buffer: the reentrancy case. */
  @Rex @RexPin(fingerprint = "4bf5430d09d97004", shape = "(b)b")
  abstract fun echoTick(tick: Tick): Tick

  @Rex @RexPin(fingerprint = "1e5c2dbfbeb5543c", shape = "()S")
  abstract fun threadName(): String

  /** Module-to-module access through the Rex-owned context: another Gradle project's module. */
  @Rex @RexPin(fingerprint = "4bf5bfd10e1dc119", shape = "()S")
  abstract fun clipboardText(): String?

  @Rex @RexPin(fingerprint = "6ba5b8d00207b1f7", shape = "(B)J")
  abstract fun checksum(bytes: ByteArray): Long

  @Rex @RexPin(fingerprint = "c46af9f088492440", shape = "(B)B")
  abstract fun reversedBytes(bytes: ByteArray): ByteArray

  @Rex @RexPin(fingerprint = "8de3cc85cdd9ccea", shape = "(b)I")
  abstract fun blobSize(blob: Blob): Int

  @Rex @RexPin(fingerprint = "3ad26e15b3eaae89", shape = "(bI)b")
  abstract fun makeBlob(name: String, size: Int): Blob

  @Rex @RexPin(fingerprint = "a3d33c7d2d247aac", shape = "(b)b")
  abstract fun totals(scores: Map<String, List<Int>>): Map<String, Int>

  @Rex @RexPin(fingerprint = "9048c08916abcb28", shape = "(bb)S")
  abstract fun pointCount(points: List<Point>, label: String): String

  @Rex @RexPin(fingerprint = "baa5e91c0c2649f3", shape = "(I)b")
  abstract fun manyPoints(count: Int): List<Point>

  @Rex @RexPin(fingerprint = "51ecae147ecb09dd", shape = "(f)V")
  abstract fun onKey(handler: (KeyEvent) -> Boolean)

  /** A Kotlin-initiated call that needs the answer now: inline on this thread. */
  @Rex @RexPin(fingerprint = "0d17ad5fb194371a", shape = "(I)Z")
  abstract fun pressKey(code: Int): Boolean

  /** The stored handler, called from a new thread: the answer, or the error code it threw. */
  @Rex @RexPin(fingerprint = "851c578872df8448", shape = "(I)S")
  abstract fun pressKeyOnThread(code: Int): String

  @Rex @RexPin(fingerprint = "c107dd62c1a8612a", shape = "()V")
  abstract fun forgetKeyHandler()

  /** A primitive lambda, stored for the benchmark. */
  @Rex @RexPin(fingerprint = "d69c0c7bcbe9d33e", shape = "(f)V")
  abstract fun onInt(handler: (Int) -> Int)

  /** A primitive `fun interface`, stored for the benchmark: its calls box nothing. */
  @Rex @RexPin(fingerprint = "d69c0c7bcbe9d33e", shape = "(f)V")
  abstract fun onPrimitive(handler: IntToInt)

  /** A `fun interface` with nothing in and nothing out, stored for the benchmark. */
  @Rex @RexPin(fingerprint = "e9b42daaf47b0db8", shape = "(f)V")
  abstract fun onAction(handler: Action)

  /** A `fun interface` with nothing in and a `Boolean` out, stored for the benchmark. */
  @Rex @RexPin(fingerprint = "cca8643b56d656a2", shape = "(f)V")
  abstract fun onReady(handler: Ready)

  /** Calls the stored primitive handler, as [pressKey] calls the key handler: -1 when there is none. */
  @Rex @RexPin(fingerprint = "82ba1d112ad22fb8", shape = "(I)I")
  abstract fun pressPrimitive(code: Int): Int

  /** Calls a primitive `fun interface` twice, and each of the other shapes once: the slot path, both ways. */
  @Rex @RexPin(fingerprint = "35c4694f4bca7ffe", shape = "(fffff)S")
  abstract fun primitives(f: IntToInt, mix: Mix, action: Action, floatOf: FloatOf, test: Test): String

  /** Calls [f] twice: a primitive in and out. */
  @Rex @RexPin(fingerprint = "96d599fe4f282570", shape = "(fI)I")
  abstract fun twice(f: (Int) -> Int, x: Int): Int

  /**
   * Buffered in and out around a closure that may call back into this module with buffered calls of
   * its own: the nested-buffer case.
   */
  @Rex @RexPin(fingerprint = "7e076367210fae06", shape = "(bf)b")
  abstract fun mapPoints(points: List<Point>, transform: (Point) -> Point): List<Point>

  /** A closure taking two arguments and returning nothing. */
  @Rex @RexPin(fingerprint = "600c6f67d99d5c8d", shape = "(bf)I")
  abstract fun each(labels: List<String>, visit: (Int, String) -> Unit): Int

  /** A closure of eight arguments, the most a lambda parameter takes, of several kinds. */
  @Rex @RexPin(fingerprint = "c24655c0244dabd8", shape = "(f)S")
  abstract fun spread(join: (Int, Long, Double, Boolean, String, Float, List<Int>, Point) -> String): String

  @Rex @RexPin(fingerprint = "bfc129ddc98f4110", shape = "(bf)b")
  abstract fun mapTarget(target: Target, transform: (Target) -> Target): Target

  @Rex @RexPin(fingerprint = "4859ef981519d32e", shape = "(Bf)B")
  abstract fun mapBytes(bytes: ByteArray, transform: (ByteArray) -> ByteArray): ByteArray

  /** Throws a coded error synchronously: Rust gets [code] as the error's code. */
  @Rex @RexPin(fingerprint = "d7c17842d6bb1ccd", shape = "(b)I")
  abstract fun failNow(code: String): Int

  /** Throws an exception with no code: Rust gets its class name as the code. */
  @Rex @RexPin(fingerprint = "d7c17842d6bb1ccd", shape = "(b)I")
  abstract fun failPlain(message: String): Int

  @Event @RexPin(fingerprint = "3bbd0fc056ca1487")
  val onToken = event<SharedRef<Token>>()

  @Rex @RexPin(fingerprint = "25057cb7bbe3e123", shape = "(b)P")
  abstract fun makeToken(name: String): SharedRef<Token>

  /** [makeToken] as an async result, after a suspension: the handle is lent until Rust has decoded the result. */
  @Rex @RexPin(fingerprint = "0d32acacf69235d4", shape = "a(b)b")
  abstract suspend fun tokenLater(name: String): SharedRef<Token>

  @Rex @RexPin(fingerprint = "ab1f1b649382c319", shape = "(b)P")
  abstract fun maybeToken(name: String?): SharedRef<Token>?

  @Rex @RexPin(fingerprint = "179d5aec405f32ad", shape = "(P)S")
  abstract fun tokenName(token: SharedRef<Token>?): String

  @Rex @RexPin(fingerprint = "2c38cc6995059d88", shape = "(bf)S")
  abstract fun withToken(name: String, use: (SharedRef<Token>) -> String): String

  @Rex @RexPin(fingerprint = "41c74fe837250e1c", shape = "(f)S")
  abstract fun fromClosure(make: () -> SharedRef<Any>?): String

  @Rex @RexPin(fingerprint = "9e64626da4582e49", shape = "(b)V")
  abstract fun emitToken(name: String)

  @Rex @RexPin(fingerprint = "6ec831b5309eb5e8", shape = "(P)V")
  abstract fun hold(value: SharedRef<Any>?)

  @Rex @RexPin(fingerprint = "3c3d80588e004bee", shape = "()P")
  abstract fun held(): SharedRef<Any>?

  @Rex @RexPin(fingerprint = "69b97dbb560d5d31", shape = "(P)S")
  abstract fun describeObject(value: SharedRef<Any>): String

  @Rex @get:RexPin(fingerprint = "247fcdd8f84a1cc3", shape = "()P") @set:RexPin(fingerprint = "cbccae09fa4e112b", shape = "(P)V")
  abstract var currentToken: SharedRef<Token>?

  /** Blocks its thread for [ms]; returns the most calls of it that were running at once so far. */
  @Rex @RexPin(fingerprint = "82ba1d112ad22fb8", shape = "(I)I")
  abstract fun blockFor(ms: Int): Int
}
