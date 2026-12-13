package dev.improve.rex

import io.github.expo.kolibri.Kolibri
import io.github.expo.kolibri.binary.BinaryBuffer

/**
 * The natives of `librex-core`: kolibri (the one copy in the process) plus the Rex C ABI. It links
 * no JSI, Hermes or React Native, so a process that only serves Rust loads nothing else.
 *
 * Loading order matters only for which library kolibri's Kotlin side believes it lives in:
 * [Kolibri.load] keeps the first name it is given. Rex names `rex-core` first, so later
 * `ExpoModulesV2.load()` calls (made by Expo's own classes) become no-ops instead of loading the
 * JSI bridge. A process that wants JavaScript loads the bridge explicitly with [loadJavaScriptBridge];
 * the bridge links `librex-core` for kolibri, so both share one binary buffer per thread.
 */
internal object RexNatives {
  const val CORE_LIBRARY = "rex-core"
  const val JS_BRIDGE_LIBRARY = "expo-modules-v2"

  init {
    // Through Kolibri alone: it marks itself loading first, which kolibri's own classes (initialized
    // while JNI_OnLoad registers their natives) require. Expo's later `Kolibri.load("expo-modules-v2")`
    // calls are then no-ops, so nothing pulls the JSI bridge in.
    Kolibri.load(CORE_LIBRARY)
  }

  fun ensureLoaded() = Unit

  fun loadJavaScriptBridge() {
    System.loadLibrary(JS_BRIDGE_LIBRARY)
  }

  /** The address of the static `rex_api` table: what a Rust library is handed at startup. */
  @JvmStatic external fun nativeApi(): Long

  @JvmStatic external fun nativeCreateHost(host: RexHost): Long

  @JvmStatic external fun nativeDestroyHost(pointer: Long)

  /** Settles the Rust call [id]: on success the result is the first [length] bytes of this thread's buffer. */
  @JvmStatic external fun nativeComplete(id: Long, ok: Boolean, length: Int, code: String?, message: String?, fields: ByteArray?)

  /** Hands the first [length] bytes of this thread's buffer to each Rust subscription in [ids]. */
  @JvmStatic external fun nativeEmit(ids: LongArray, length: Int)

  /** Reports activity [id] created or destroyed to the Rust subscribers of `rex_api.activity_subscribe`. */
  @JvmStatic external fun nativeActivity(id: Int, created: Boolean)

  /**
   * Runs the Rust closure behind [function] inline: its arguments are the first [length] bytes of
   * this thread's buffer; returns the result's length there, or throws [RexCallException].
   */
  @JvmStatic external fun nativeCallClosure(function: RustFunction, pointer: Long, length: Int): Int

  /**
   * Runs the Rust closure behind [function] inline with its arguments in eight 64-bit slots ([io.github.expo.modules.v2.converters.SlotFunction]'s
   * encoding): the primitive path, which allocates nothing. Returns the result's slot, or throws [RexCallException].
   */
  @JvmStatic external fun nativeCallSlots(
    function: RustFunction, pointer: Long,
    a0: Long, a1: Long, a2: Long, a3: Long, a4: Long, a5: Long, a6: Long, a7: Long,
  ): Long

  /** [nativeCallClosure] with arguments too large for the thread's buffer: the first [length] bytes of [arguments]. */
  @JvmStatic @JvmName("nativeCallClosureBuffer") external fun nativeCallClosureBuffer(function: RustFunction, pointer: Long, arguments: BinaryBuffer, length: Int): Int

  /**
   * Starts the async Rust closure behind [function] for the call [id]: its arguments are the first [length]
   * bytes of [arguments], or of this thread's buffer when that is null. Returns the result's length on this
   * thread's buffer when the future was ready at once, or -2 (pending); throws [RexCallException].
   */
  @JvmStatic @JvmName("nativeStartClosure") external fun nativeStartClosure(function: RustFunction, pointer: Long, arguments: BinaryBuffer?, length: Int, id: Long): Int

  /** The call [id] was cancelled: Rust drops its future. */
  @JvmStatic external fun nativeCancelClosure(function: RustFunction, pointer: Long, id: Long)

  /** Whether a shared library whose file name contains [name] is mapped into this process. */
  @JvmStatic external fun nativeIsLoaded(name: String): Boolean
}
