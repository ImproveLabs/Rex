package dev.rexcspike.module

import dev.improve.rexc.RexcHost

/**
 * The Kotlin side of the module's Rust library (`../rust`, bindings generated from this module's
 * own compile-time manifest). Every call takes the Rexc host the app started.
 */
object RexcSpikeRust {
  init {
    System.loadLibrary("rexc_spike")
  }

  private val host: RexcHost
    get() = requireNotNull(dev.improve.rexc.RexcAndroidContext.current) { "Rexc has not started" }

  fun boot(): String = boot(RexcHost.apiPointer, host.nativePointer)
  fun pings(): String = pings0()
  fun ping(count: Int): String = ping(RexcHost.apiPointer, host.nativePointer, count)
  fun readNote(): String = readNote(RexcHost.apiPointer, host.nativePointer)
  fun writeNote(note: String): String = writeNote(RexcHost.apiPointer, host.nativePointer, note)
  fun identity(): String = identity(RexcHost.apiPointer, host.nativePointer)
  fun environment(): String = environment(RexcHost.apiPointer, host.nativePointer)
  fun applyClosure(value: Int): String = applyClosure(RexcHost.apiPointer, host.nativePointer, value)
  fun pulseSubscribe(): String = pulseSubscribe(RexcHost.apiPointer, host.nativePointer)
  fun pulseUnsubscribe(): String = pulseUnsubscribe0()
  fun pulses(): String = pulses0()
  fun installIntHandler(): String = installIntHandler(RexcHost.apiPointer, host.nativePointer)
  fun loop(kind: Int, iterations: Int): Long = loop(RexcHost.apiPointer, host.nativePointer, kind, iterations)

  @JvmStatic private external fun boot(api: Long, host: Long): String
  @JvmStatic private external fun pings0(): String
  @JvmStatic private external fun ping(api: Long, host: Long, count: Int): String
  @JvmStatic private external fun readNote(api: Long, host: Long): String
  @JvmStatic private external fun writeNote(api: Long, host: Long, note: String): String
  @JvmStatic private external fun identity(api: Long, host: Long): String
  @JvmStatic private external fun environment(api: Long, host: Long): String
  @JvmStatic private external fun applyClosure(api: Long, host: Long, value: Int): String
  @JvmStatic private external fun pulseSubscribe(api: Long, host: Long): String
  @JvmStatic private external fun pulseUnsubscribe0(): String
  @JvmStatic private external fun pulses0(): String
  @JvmStatic private external fun installIntHandler(api: Long, host: Long): String
  @JvmStatic private external fun loop(api: Long, host: Long, kind: Int, iterations: Int): Long

  /** The static-native floor for the Kotlin-to-Rust closure numbers. */
  @JvmStatic external fun nativeAdd(a: Int, b: Int): Int
}
