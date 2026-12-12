package rex.test

import io.github.expo.modules.v2.Module
import java.lang.ref.WeakReference
import dev.improve.rex.Rex
import dev.improve.rex.RexBuffer
import dev.improve.rex.RexBufferException
import dev.improve.rex.RexModule
import rex.test.buffers.FrameView
import rex.test.buffers.WristV0View
import rex.test.buffers.WristView
import kotlin.math.sqrt

/**
 * Rex buffers from Kotlin's side: the frame buffer Kotlin owns and hands to Rust once, the per-frame
 * exchange (Kotlin checks Rust's last commands and writes the next input, through generated views),
 * and the members the call-scoped, lifetime and drift scenarios call.
 */
@RexModule(name = "RexBuffers")
class BufferModule : Module() {
  companion object {
    /** Set by a test: ThreadMXBean on a JVM, Debug on ART. */
    @JvmStatic var counter: java.util.function.LongSupplier? = null
  }

  private var frame: RexBuffer? = RexBuffer.allocate(FrameView.BYTES)
  private var view: FrameView? = FrameView(frame!!)
  private var weak = WeakReference(frame)

  @Volatile private var checked = 0
  @Volatile private var errors = 0
  @Volatile private var firstError = ""
  @Volatile private var lastAddress = 0L

  /** The frame buffer: handed to Rust once (Rust takes a global reference to it). */
  @Rex
  fun frame(): RexBuffer = frame ?: throw RexBufferException(RexBuffer.ERR_CLOSED, "the frame buffer was forgotten")

  /**
   * One frame from Kotlin's side: checks the commands Rust wrote for `tick - 1`, then writes the input
   * for `tick`. Allocates nothing: every access is a generated view's ByteBuffer read or write.
   */
  @Rex
  fun exchange(tick: Int) {
    val view = view ?: return
    if (tick > 1 && view.seq == tick - 1) check(view, tick - 1)
    FrameInput.write(view, tick)
    view.seq = tick
  }

  /** This thread's Java-heap bytes so far, from the counter a test installs ([counter]); -1 without one. */
  @Rex fun allocatedBytes(): Long = counter?.asLong ?: -1L

  @Rex fun resetChecks() { checked = 0; errors = 0; firstError = "" }
  @Rex fun checked(): Int = checked
  @Rex fun errors(): Int = errors
  @Rex fun firstError(): String = firstError

  private fun check(view: FrameView, tick: Int) {
    val problem = FrameInput.problem(view, tick)
    if (problem == null) {
      checked++
    } else {
      if (errors == 0) firstError = "frame $tick: $problem"
      errors++
    }
  }

  // --- Call-scoped -------------------------------------------------------------------------------

  /** Writes [value] at [offset] and returns the same buffer; records the address Kotlin sees. */
  @Rex
  fun touch(buffer: RexBuffer, offset: Int, value: Int): RexBuffer {
    lastAddress = BufferKit.address(buffer.io)
    buffer.io.put(offset, value.toByte())
    return buffer
  }

  /** The sum of the bytes at every [stride]th offset: proves Kotlin reads what Rust wrote. */
  @Rex
  fun sum(buffer: RexBuffer, stride: Int): Long {
    var sum = 0L
    var offset = 0
    while (offset < buffer.size) {
      sum += buffer.io.get(offset).toLong() and 0xff
      offset += stride
    }
    return sum
  }

  @Rex fun lastAddress(): Long = lastAddress

  /** Takes a buffer and hands it straight back. */
  @Rex fun echo(buffer: RexBuffer): RexBuffer = buffer

  /** The copying path beside [echo]: a ByteArray in, the same ByteArray out (one copy each way). */
  @Rex fun echoBytes(data: ByteArray): ByteArray = data

  /** Takes a buffer and does nothing: the cost of handing one over. */
  @Rex fun take(buffer: RexBuffer) = Unit

  /** A suspend member taking a buffer: the async call path, which must refuse a closed buffer too. */
  @Rex suspend fun sumLater(buffer: RexBuffer): Int {
    kotlinx.coroutines.yield()
    var sum = 0
    for (i in 0 until minOf(buffer.size, 64)) sum += buffer.io.get(i).toInt()
    return sum
  }

  /** The floor beside [take]: a call with one Int. */
  @Rex fun nop(value: Int) = Unit

  /**
   * The copying frame: Rust's commands arrive as bytes, the input goes back as bytes (the
   * shape without shared buffers: a packet copied across per call).
   */
  @Rex
  fun exchangeBytes(commands: ByteArray, tick: Int): ByteArray {
    val view = view ?: return commands
    view.buffer.io.duplicate().apply { position(576); put(commands, 576, 64) }
    FrameInput.write(view, tick)
    val out = ByteArray(FrameView.BYTES)
    view.buffer.io.duplicate().get(out)
    return out
  }

  // --- Lifetime ----------------------------------------------------------------------------------

  /** Retires the frame buffer (Rust may still hold it). */
  @Rex fun closeFrame() { frame?.close() }

  /** A new frame buffer, replacing the old one. */
  @Rex
  fun freshFrame(): RexBuffer {
    val buffer = RexBuffer.allocate(FrameView.BYTES)
    frame = buffer
    view = FrameView(buffer)
    weak = WeakReference(buffer)
    return buffer
  }

  /**
   * [freshFrame] as an async result, after a suspension: the buffer's handle rides the result, lent until Rust has
   * decoded it, so Rust holds the buffer as it would a non-suspend result.
   */
  @Rex
  suspend fun frameLater(): RexBuffer {
    kotlinx.coroutines.yield()
    return freshFrame()
  }

  /** The same without suspending: it completes inside the call that starts it, before Rust awaits anything. */
  @Rex suspend fun frameNow(): RexBuffer = freshFrame()

  /** A closed buffer as an async result: Rust refuses it when it decodes the result, as it refuses a hand-over. */
  @Rex
  suspend fun closedLater(): RexBuffer {
    kotlinx.coroutines.yield()
    return RexBuffer.allocate(8).also { it.close() }
  }

  /** Kotlin lets go of every reference to the frame buffer. */
  @Rex fun forgetFrame() { frame = null; view = null }

  /** Whether the garbage collector has freed the last frame buffer (after a few collections). */
  @Rex
  fun frameCollected(): Boolean {
    repeat(6) {
      System.gc()
      @Suppress("DEPRECATION") System.runFinalization()
      if (weak.get() == null) return true
      Thread.sleep(20)
    }
    return weak.get() == null
  }

  /** Whether Kotlin can make a view of [buffer] now, or the error code it gets. */
  @Rex
  fun viewStatus(buffer: RexBuffer): String {
    buffer.close()
    return try { FrameView(buffer); "ok" } catch (e: RexBufferException) { e.code }
  }

  // --- Drift -------------------------------------------------------------------------------------

  /** A view from a stale generated layout: "ok", or the error it raised. */
  @Rex
  fun staleView(buffer: RexBuffer): String =
    try { WristV0View(buffer); "ok" } catch (e: RexBufferException) { "${e.code}: ${e.message}" }

  /** A view from the current generated layout. */
  @Rex
  fun wristView(buffer: RexBuffer): String =
    try { WristView(buffer); "ok" } catch (e: RexBufferException) { "${e.code}: ${e.message}" }
}

/** Kotlin's half of a frame: the input it writes for a tick, and the check of what Rust computed. */
object FrameInput {
  /// Writes the input records only: publishing them (`seq`) is the caller's, plainly before a call or
  /// with a Release store for the no-call mode.
  fun write(view: FrameView, tick: Int) {
    val wrist = view.wrist
    val t = tick.toFloat()
    wrist.op = tick % 3
    wrist.time = tick * 16_666_667L
    wrist.window.tx = t * 0.5f; wrist.window.ty = 1.25f; wrist.window.tz = -t
    wrist.point.x = 0.25f; wrist.point.y = t * 0.125f; wrist.point.z = 2f
    wrist.aim.qx = 0.1f; wrist.aim.qy = 0.2f; wrist.aim.qz = t * 0.01f; wrist.aim.qw = 0.97f
    wrist.hand.tx = t; wrist.hand.ty = 2f; wrist.hand.tz = 0.5f
    wrist.head.x = 1f; wrist.head.y = t * 0.5f; wrist.head.z = -0.5f
    wrist.limit = 1.5f + (tick % 5)
    view.gesture.op = tick % 4
    view.gesture.input = tick
    view.gesture.time = tick.toLong()
  }

  /** Null when Rust's outputs for [tick] are what Rust's computation gives; else what differs. */
  fun problem(view: FrameView, tick: Int): String? {
    val wrist = view.wrist
    val t = tick.toFloat()
    val op = tick % 3
    val time = tick * 16_666_667L
    val limit = 1.5f + (tick % 5)
    if (wrist.step != op + (time % 7).toInt()) return "step ${wrist.step}"
    val x = t * 0.5f + 0.25f * limit
    val y = 1.25f + t * 0.125f * limit
    val z = -t + 2f * limit
    val result = wrist.result
    if (result.tx != x || result.ty != y || result.tz != z) return "result ${result.tx},${result.ty},${result.tz}"
    if (result.qz != t * 0.01f || result.qw != 0.97f) return "rotation"
    val dx = t - 1f
    val dy = 2f - t * 0.5f
    val dz = 0.5f + 0.5f
    val radius = sqrt(dx * dx + dy * dy + dz * dz)
    if (wrist.radius != radius) return "radius ${wrist.radius} != $radius"
    if (view.gesture.result != tick * 2 + tick % 4) return "gesture ${view.gesture.result}"
    val first = view.commands(0)
    val second = view.commands(1)
    if (first.kind != 1 || first.window != op || first.x != x || first.scale != radius || first.frame != tick) return "command 0"
    if (second.kind != 2 || second.window != tick || second.x != limit || second.z != time.toFloat() || second.frame != tick) return "command 1"
    return null
  }

  /** [write] through a snapshot (committed by the caller). */
  fun write(view: FrameView.Snapshot, tick: Int) {
    val wrist = view.wrist
    val t = tick.toFloat()
    wrist.op = tick % 3
    wrist.time = tick * 16_666_667L
    wrist.window.tx = t * 0.5f; wrist.window.ty = 1.25f; wrist.window.tz = -t
    wrist.point.x = 0.25f; wrist.point.y = t * 0.125f; wrist.point.z = 2f
    wrist.aim.qx = 0.1f; wrist.aim.qy = 0.2f; wrist.aim.qz = t * 0.01f; wrist.aim.qw = 0.97f
    wrist.hand.tx = t; wrist.hand.ty = 2f; wrist.hand.tz = 0.5f
    wrist.head.x = 1f; wrist.head.y = t * 0.5f; wrist.head.z = -0.5f
    wrist.limit = 1.5f + (tick % 5)
    view.gesture.op = tick % 4
    view.gesture.input = tick
    view.gesture.time = tick.toLong()
  }

  /** [problem] through a snapshot (loaded by the caller). */
  fun problem(view: FrameView.Snapshot, tick: Int): String? {
    val wrist = view.wrist
    val t = tick.toFloat()
    val op = tick % 3
    val time = tick * 16_666_667L
    val limit = 1.5f + (tick % 5)
    if (wrist.step != op + (time % 7).toInt()) return "step ${wrist.step}"
    val x = t * 0.5f + 0.25f * limit
    val y = 1.25f + t * 0.125f * limit
    val z = -t + 2f * limit
    val result = wrist.result
    if (result.tx != x || result.ty != y || result.tz != z) return "result ${result.tx},${result.ty},${result.tz}"
    if (result.qz != t * 0.01f || result.qw != 0.97f) return "rotation"
    val dx = t - 1f
    val dy = 2f - t * 0.5f
    val dz = 0.5f + 0.5f
    val radius = sqrt(dx * dx + dy * dy + dz * dz)
    if (wrist.radius != radius) return "radius ${wrist.radius} != $radius"
    if (view.gesture.result != tick * 2 + tick % 4) return "gesture ${view.gesture.result}"
    val first = view.commands(0)
    val second = view.commands(1)
    if (first.kind != 1 || first.window != op || first.x != x || first.scale != radius || first.frame != tick) return "command 0"
    if (second.kind != 2 || second.window != tick || second.x != limit || second.z != time.toFloat() || second.frame != tick) return "command 1"
    return null
  }
}
