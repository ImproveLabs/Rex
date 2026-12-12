// Written by hand in the form rex-codegen generates (REX.md, Appendix A), until it generates this file.
package rex.test

import dev.improve.rex.Rex
import dev.improve.rex.RexBuffer
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import io.github.expo.modules.v2.Module

@RexSpec(name = "RexBuffers")
abstract class RexBuffersSpec : Module() {
  /** The frame buffer: handed to Rust once (Rust takes a global reference to it). */
  @Rex @RexPin(fingerprint = "6868b10082375f77", shape = "()X")
  abstract fun frame(): RexBuffer

  /**
   * One frame from Kotlin's side: checks the commands Rust wrote for `tick - 1`, then writes the input
   * for `tick`. Allocates nothing: every access is a generated view's ByteBuffer read or write.
   */
  @Rex @RexPin(fingerprint = "a2cf72fd08dcde78", shape = "(I)V")
  abstract fun exchange(tick: Int)

  /** This thread's Java-heap bytes so far, from the counter a test installs ([counter]); -1 without one. */
  @Rex @RexPin(fingerprint = "f6d0ea7c36c2ddce", shape = "()J")
  abstract fun allocatedBytes(): Long

  @Rex @RexPin(fingerprint = "c107dd62c1a8612a", shape = "()V")
  abstract fun resetChecks()

  @Rex @RexPin(fingerprint = "b6b685a084509a00", shape = "()I")
  abstract fun checked(): Int

  @Rex @RexPin(fingerprint = "b6b685a084509a00", shape = "()I")
  abstract fun errors(): Int

  @Rex @RexPin(fingerprint = "1e5c2dbfbeb5543c", shape = "()S")
  abstract fun firstError(): String

  /** Writes [value] at [offset] and returns the same buffer; records the address Kotlin sees. */
  @Rex @RexPin(fingerprint = "19a6bca9a01087a6", shape = "(XII)X")
  abstract fun touch(buffer: RexBuffer, offset: Int, value: Int): RexBuffer

  /** The sum of the bytes at every [stride]th offset: proves Kotlin reads what Rust wrote. */
  @Rex @RexPin(fingerprint = "98ce5e99fbcfd249", shape = "(XI)J")
  abstract fun sum(buffer: RexBuffer, stride: Int): Long

  @Rex @RexPin(fingerprint = "f6d0ea7c36c2ddce", shape = "()J")
  abstract fun lastAddress(): Long

  /** Takes a buffer and hands it straight back. */
  @Rex @RexPin(fingerprint = "24ab102cfcacafc8", shape = "(X)X")
  abstract fun echo(buffer: RexBuffer): RexBuffer

  /** The copying path beside [echo]: a ByteArray in, the same ByteArray out (one copy each way). */
  @Rex @RexPin(fingerprint = "c46af9f088492440", shape = "(B)B")
  abstract fun echoBytes(data: ByteArray): ByteArray

  /** Takes a buffer and does nothing: the cost of handing one over. */
  @Rex @RexPin(fingerprint = "f8f9709f33899b27", shape = "(X)V")
  abstract fun take(buffer: RexBuffer)

  /** A suspend member taking a buffer: the async call path, which must refuse a closed buffer too. */
  @Rex @RexPin(fingerprint = "48df034224200e1d", shape = "a(X)b")
  abstract suspend fun sumLater(buffer: RexBuffer): Int

  /** The floor beside [take]: a call with one Int. */
  @Rex @RexPin(fingerprint = "a2cf72fd08dcde78", shape = "(I)V")
  abstract fun nop(value: Int)

  /**
   * The copying frame: Rust's commands arrive as bytes, the input goes back as bytes (the
   * shape without shared buffers: a packet copied across per call).
   */
  @Rex @RexPin(fingerprint = "d25d07699670069a", shape = "(BI)B")
  abstract fun exchangeBytes(commands: ByteArray, tick: Int): ByteArray

  /** Retires the frame buffer (Rust may still hold it). */
  @Rex @RexPin(fingerprint = "c107dd62c1a8612a", shape = "()V")
  abstract fun closeFrame()

  /** A new frame buffer, replacing the old one. */
  @Rex @RexPin(fingerprint = "6868b10082375f77", shape = "()X")
  abstract fun freshFrame(): RexBuffer

  /**
   * [freshFrame] as an async result, after a suspension: the buffer's handle rides the result, lent until Rust has
   * decoded it, so Rust holds the buffer as it would a non-suspend result.
   */
  @Rex @RexPin(fingerprint = "25580cf16a0a65ea", shape = "a()b")
  abstract suspend fun frameLater(): RexBuffer

  /** The same without suspending: it completes inside the call that starts it, before Rust awaits anything. */
  @Rex @RexPin(fingerprint = "25580cf16a0a65ea", shape = "a()b")
  abstract suspend fun frameNow(): RexBuffer

  /** A closed buffer as an async result: Rust refuses it when it decodes the result, as it refuses a hand-over. */
  @Rex @RexPin(fingerprint = "25580cf16a0a65ea", shape = "a()b")
  abstract suspend fun closedLater(): RexBuffer

  /** Kotlin lets go of every reference to the frame buffer. */
  @Rex @RexPin(fingerprint = "c107dd62c1a8612a", shape = "()V")
  abstract fun forgetFrame()

  /** Whether the garbage collector has freed the last frame buffer (after a few collections). */
  @Rex @RexPin(fingerprint = "52a533aeba98addc", shape = "()Z")
  abstract fun frameCollected(): Boolean

  /** Whether Kotlin can make a view of [buffer] now, or the error code it gets. */
  @Rex @RexPin(fingerprint = "745bf24eda2c0ecb", shape = "(X)S")
  abstract fun viewStatus(buffer: RexBuffer): String

  /** A view from a stale generated layout: "ok", or the error it raised. */
  @Rex @RexPin(fingerprint = "745bf24eda2c0ecb", shape = "(X)S")
  abstract fun staleView(buffer: RexBuffer): String

  /** A view from the current generated layout. */
  @Rex @RexPin(fingerprint = "745bf24eda2c0ecb", shape = "(X)S")
  abstract fun wristView(buffer: RexBuffer): String
}
