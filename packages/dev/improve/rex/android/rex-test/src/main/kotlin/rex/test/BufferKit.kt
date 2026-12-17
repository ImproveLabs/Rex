package rex.test

import java.nio.ByteBuffer
import dev.improve.rex.RexBuffer
import dev.improve.rex.RexHost

/** The Rust test kit's buffer scenarios (`rust/rex-android-testkit/src/buffers.rs`). */
object BufferKit {
  init {
    RustKit // loads the test kit
  }

  @JvmStatic external fun frameLoop(api: Long, host: Long, frames: Int): String
  @JvmStatic external fun callScoped(api: Long, host: Long, len: Int): String
  @JvmStatic external fun lifetime(api: Long, host: Long): String
  @JvmStatic external fun drift(api: Long, host: Long): String
  @JvmStatic external fun rustThreads(api: Long, host: Long, frames: Int): String
  @JvmStatic external fun bench(api: Long, host: Long, iterations: Int): String
  /** The address JNI reports for a direct buffer's memory: what Kotlin "sees". */
  @JvmStatic external fun address(buffer: ByteBuffer): Long
  /** The Kotlin views as Rust generates them now (compared with the checked-in file). */
  @JvmStatic external fun kotlinViews(): String

  // The Kotlin-driven frame: hand a buffer over once, then one plain JNI call per frame.
  @JvmStatic external fun bind(api: Long, host: Long, buffer: RexBuffer): Long
  @JvmStatic external fun step(handle: Long)
  @JvmStatic external fun unbind(handle: Long)
  /** The copying path: [packet] copied into Rust, computed on, copied back. */
  @JvmStatic external fun stepCopy(handle: Long, packet: ByteArray): Int
  /** Starts counting Rust allocations (true), or stops and returns the count (false). */
  @JvmStatic external fun countAllocations(on: Boolean): Long

  // The no-call mode: a Rust thread answers each `seq` with `ack`.
  @JvmStatic external fun startResponder(api: Long, host: Long, buffer: RexBuffer): Long
  @JvmStatic external fun stopResponder(handle: Long): Long

  fun frameLoop(host: RexHost, frames: Int) = parse(frameLoop(RexHost.apiPointer, host.nativePointer, frames))
  fun callScoped(host: RexHost, len: Int) = parse(callScoped(RexHost.apiPointer, host.nativePointer, len))
  fun lifetime(host: RexHost) = parse(lifetime(RexHost.apiPointer, host.nativePointer))
  fun drift(host: RexHost) = parse(drift(RexHost.apiPointer, host.nativePointer))
  fun rustThreads(host: RexHost, frames: Int) = parse(rustThreads(RexHost.apiPointer, host.nativePointer, frames))
  fun bench(host: RexHost, iterations: Int) = parse(bench(RexHost.apiPointer, host.nativePointer, iterations))
  fun bind(host: RexHost, buffer: RexBuffer) = bind(RexHost.apiPointer, host.nativePointer, buffer)
  fun startResponder(host: RexHost, buffer: RexBuffer) = startResponder(RexHost.apiPointer, host.nativePointer, buffer)

  /** `key=value` lines into a map. */
  fun parse(report: String): Map<String, String> =
    report.lines().filter { '=' in it }.associate { it.substringBefore('=') to it.substringAfter('=').trim() }
}
