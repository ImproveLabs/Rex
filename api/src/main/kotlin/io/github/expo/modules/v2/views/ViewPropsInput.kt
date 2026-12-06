package io.github.expo.modules.v2.views

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.kolibri.binary.BinaryBuffer
import io.github.expo.modules.v2.binary.newSharedView
import io.github.expo.modules.v2.logging.platformLogger
import io.github.expo.modules.v2.types.CommonDescriptors
import io.github.expo.modules.v2.types.TypeDescriptor
import io.github.expo.modules.v2.types.anyConverter

/**
 * The props one commit sets, as a view's `decode` method reads them. See [ViewPropsDecoder] for that
 * method's shape, and `ViewPropsCodec.h` for the layout.
 *
 * A prop crosses by its wire kind, which its type decides:
 * - **Raw.** A `Double`, `Float`, `Int`, `Long` or `Boolean` is in the bridge buffer in its natural
 *   width, with no JNI box. Read a non-null one with [double], [float], [int], [long] or [boolean],
 *   and a nullable one with [slot], which boxes it in Kotlin. A nullable scalar is never null on the
 *   wire: `null` crosses as a reset.
 * - **Buffered.** A type with [io.github.expo.modules.v2.types.AnyType.useBuffer] set is in the
 *   bridge buffer in the format of its converter, after its `i32` length. Read it with [buffered] or
 *   [bufferedString].
 * - **Object.** Any other type is a JNI value in the thread's object array. Read it with [slot].
 *
 * When the bridge buffer is in use or the commit doesn't fit it, every prop is in the object array
 * instead; the readers hide that.
 *
 * Each reader takes the prop's index, the value the props have now and the default. A prop the
 * commit doesn't set keeps its value, and a prop it resets (`null` in JavaScript) gets the default.
 * A prop whose value Kotlin can't convert, such as an unknown enum entry, keeps its value; the
 * other props of the commit still apply. Each reader also records whether the prop's value changed.
 *
 * Props are read in increasing index order. One that the decoder doesn't read is skipped.
 */
@CalledFromNative(by = "expo-modules-v2/jni/JViewPropsInput.h")
class ViewPropsInput internal constructor() {
  private var decoder: ViewPropsDecoder<*>? = null
  private var wires: ByteArray = EMPTY_WIRES

  /** How many mask words the decoder's props use. */
  private var words = 0

  /** The props the commit sets to a value. */
  private val setWords = LongArray(MASK_WORDS)

  /** The props the commit resets to their defaults. */
  private val resetWords = LongArray(MASK_WORDS)

  /** The props whose value the commit changed, as the readers find them; [words] of them are used. */
  @PublishedApi
  internal val changedWords = LongArray(MASK_WORDS)

  /** Whether the readers found any prop whose value changed. */
  @PublishedApi
  internal val anyChanged: Boolean
    get() {
      for (w in 0 until words) {
        if (changedWords[w] != 0L) return true
      }
      return false
    }

  @PublishedApi
  internal val wordCount: Int get() = words

  private fun markChanged(index: Int) {
    val w = index ushr 6
    changedWords[w] = changedWords[w] or (1L shl index)
  }

  /** Whether the commit sets or resets any prop. */
  @PublishedApi
  internal var anyTouched = false
    private set

  /** A view of the calling thread's bridge buffer. The buffer of a thread never moves. */
  private val buf: BinaryBuffer = BinaryBuffer.newSharedView()

  /** The props that cross as JNI values, in index order, or null. */
  private var objects: Array<Any?>? = null
  private var objectCursor = 0
  private var objectCount = 0

  /** Whether every value is in [objects]. */
  private var slow = false

  /** The lowest prop index whose value is not read or skipped yet. */
  private var nextUnread = 0

  internal var inUse = false
    private set

  fun isSet(index: Int): Boolean = setWords[index ushr 6] and (1L shl index) != 0L

  fun isReset(index: Int): Boolean = resetWords[index ushr 6] and (1L shl index) != 0L

  /** The first prop at or after [from] that the commit sets or resets, or -1. */
  fun nextTouched(from: Int): Int {
    var w = from ushr 6
    if (w >= words) return -1
    var word = (setWords[w] or resetWords[w]) and (-1L shl from)
    while (true) {
      if (word != 0L) return (w shl 6) + java.lang.Long.numberOfTrailingZeros(word)
      if (++w == words) return -1
      word = setWords[w] or resetWords[w]
    }
  }

  fun double(index: Int, current: Double, default: Double): Double {
    if (!isSet(index)) {
      return unset(index, current, default)
    }

    seekRaw(index, ViewPropsDecoder.WIRE_DOUBLE)

    val value = if (slow) {
      takeObject() as Double
    } else {
      buf.getDouble()
    }

    if (value != current) {
      markChanged(index)
    }

    return value
  }

  fun float(index: Int, current: Float, default: Float): Float {
    if (!isSet(index)) {
      return unset(index, current, default)
    }

    seekRaw(index, ViewPropsDecoder.WIRE_FLOAT)

    val value = if (slow) {
      takeObject() as Float
    } else {
      buf.getFloat()
    }

    if (value != current) {
      markChanged(index)
    }

    return value
  }

  fun int(index: Int, current: Int, default: Int): Int {
    if (!isSet(index)) {
      return unset(index, current, default)
    }

    seekRaw(index, ViewPropsDecoder.WIRE_INT)

    val value = if (slow) {
      takeObject() as Int
    } else {
      buf.getInt()
    }

    if (value != current) {
      markChanged(index)
    }

    return value
  }

  fun long(index: Int, current: Long, default: Long): Long {
    if (!isSet(index)) {
      return unset(index, current, default)
    }

    seekRaw(index, ViewPropsDecoder.WIRE_LONG)

    val value = if (slow) {
      takeObject() as Long
    } else {
      buf.getLong()
    }

    if (value != current) {
      markChanged(index)
    }

    return value
  }

  fun boolean(index: Int, current: Boolean, default: Boolean): Boolean {
    if (!isSet(index)) {
      return unset(index, current, default)
    }

    seekRaw(index, ViewPropsDecoder.WIRE_BOOLEAN)

    val value = if (slow) {
      takeObject() as Boolean
    } else {
      buf.getBoolean()
    }

    if (value != current) {
      markChanged(index)
    }

    return value
  }

  /**
   * A prop that crosses as a JNI object, such as a `String`, an enum or a `URL` that doesn't use the
   * buffer, whose converter turns the JNI value into the prop's type; or a prop that crosses as a
   * scalar but can't be read as a non-null one, read raw from the buffer and boxed here: a nullable
   * scalar, or a type converted from a scalar, such as a `Duration` or an `Int`-backed enum.
   *
   * [type] is the prop's descriptor, as the generated code holds it in a `type$N` field: the same
   * one its `ViewPropSpec` declares.
   */
  @Suppress("UNCHECKED_CAST")
  fun <T> slot(index: Int, current: T, default: T, type: TypeDescriptor): T {
    if (!isSet(index)) {
      return unset(index, current, default)
    }

    seek(index)
    val wire = wires[index]
    if (slow || wire == ViewPropsDecoder.WIRE_OBJECT) {
      return fromObject(index, current, type)
    }

    // A nullable scalar, raw in the buffer: boxed here, in Kotlin, with no JNI.
    val raw: Any = when (wire) {
      ViewPropsDecoder.WIRE_DOUBLE -> buf.getDouble()
      ViewPropsDecoder.WIRE_FLOAT -> buf.getFloat()
      ViewPropsDecoder.WIRE_INT -> buf.getInt()
      ViewPropsDecoder.WIRE_LONG -> buf.getLong()
      ViewPropsDecoder.WIRE_BOOLEAN -> buf.getBoolean()
      else -> throw IllegalStateException("Prop $index doesn't cross as an object or a scalar")
    }

    // A type that crosses as a scalar but isn't one, such as a `Duration` or an `Int`-backed enum,
    // is converted from the raw scalar read above. That scalar came from the buffer, not over JNI:
    // `fromJni` only takes it because its JNI value has the same shape (a boxed `Double`, `Int`, ...).
    // Unless the prop opts into `buffered()`, it takes no length prefix, presence byte or
    // `readFromBuffer` call.
    val converter = type.anyConverter
    val value = if (converter.isPassthrough) {
      raw as T
    } else {
      try {
        converter.fromJni(raw) as T
      } catch (error: Exception) {
        reportUnconverted(index, error)
        current
      }
    }

    if (refChanged(value, current)) {
      markChanged(index)
    }
    return value
  }

  /** A prop that rides the bridge buffer, read with the converter of its descriptor, [type]. */
  @Suppress("UNCHECKED_CAST")
  fun <T> buffered(index: Int, current: T, default: T, type: TypeDescriptor): T =
    readBuffered(index, current, default, type) { type.anyConverter.readFromBuffer(this) as T }

  /**
   * A non-null `String` prop that rides the bridge buffer, read without a converter, as
   * `TrampolineArguments.nextString` reads an argument.
   */
  fun bufferedString(index: Int, current: String, default: String): String =
    readBuffered(index, current, default, CommonDescriptors.STRING) { getString() }

  /** [type] converts the JNI value when every prop crosses as an object; [read] reads the buffer. */
  private inline fun <T> readBuffered(
    index: Int,
    current: T,
    default: T,
    type: TypeDescriptor,
    read: BinaryBuffer.() -> T,
  ): T {
    if (!isSet(index)) {
      return unset(index, current, default)
    }

    seek(index)
    check(wires[index] == ViewPropsDecoder.WIRE_BUFFERED) { "Prop $index doesn't ride the buffer" }
    if (slow) {
      return fromObject(index, current, type)
    }

    // Each value comes after its length, so a value that fails to read leaves the next ones intact.
    val length = buf.getInt()
    val end = buf.position + length
    val value = try {
      buf.read()
    } catch (error: Exception) {
      reportUnconverted(index, error)
      current
    } finally {
      buf.position = end
    }

    if (refChanged(value, current)) {
      markChanged(index)
    }
    return value
  }

  @Suppress("UNCHECKED_CAST")
  private fun <T> fromObject(index: Int, current: T, type: TypeDescriptor): T {
    val raw = takeObject()
    val converter = type.anyConverter
    val value = try {
      if (raw != null && converter.isPassthrough) {
        raw as T
      } else {
        converter.fromJni(raw) as T
      }
    } catch (error: Exception) {
      reportUnconverted(index, error)
      current
    }

    if (refChanged(value, current)) {
      markChanged(index)
    }
    return value
  }

  /** The value of a prop the commit doesn't set: its default when it resets it, else [current]. */
  private fun <T> unset(index: Int, current: T, default: T): T {
    if (!isReset(index)) {
      return current
    }
    if (refChanged(default, current)) {
      markChanged(index)
    }
    return default
  }

  private fun takeObject(): Any? = objects!![objectCursor++]

  private fun seekRaw(index: Int, wire: Byte) {
    seek(index)
    check(wires[index] == wire) { "Prop $index crosses as wire kind ${wires[index]}, not $wire" }
  }

  /** Skips the set props before [index] that the decoder didn't read, then marks [index] read. */
  private fun seek(index: Int) {
    if (index < nextUnread) {
      throw IllegalStateException("Prop $index is read out of order")
    }
    var skipped = PropsMask.nextSetBit(setWords, words, nextUnread)
    while (skipped in 0 until index) {
      skip(skipped)
      skipped = PropsMask.nextSetBit(setWords, words, skipped + 1)
    }
    nextUnread = index + 1
  }

  private fun skip(index: Int) {
    if (slow) {
      objectCursor++
      return
    }
    when (wires[index]) {
      ViewPropsDecoder.WIRE_BOOLEAN -> buf.position += 1
      ViewPropsDecoder.WIRE_INT, ViewPropsDecoder.WIRE_FLOAT -> buf.position += 4
      ViewPropsDecoder.WIRE_LONG, ViewPropsDecoder.WIRE_DOUBLE -> buf.position += 8
      ViewPropsDecoder.WIRE_BUFFERED -> {
        val length = buf.getInt()
        buf.position += length
      }

      else -> objectCursor++
    }
  }

  private fun decoderOf(): ViewPropsDecoder<*> = checkNotNull(decoder) { "No props are being decoded" }

  private fun reportUnconverted(index: Int, error: Exception) {
    platformLogger.warn("View prop '${decoderOf().props[index].name}' was not applied", error)
  }

  /**
   * Starts reading the props of one commit: releases the [releasedCount] handles at the start of the
   * bridge buffer, before anything can fail, then reads the commit's masks.
   */
  @PublishedApi
  internal fun begin(
    decoder: ViewPropsDecoder<*>,
    payloadLength: Int,
    releasedCount: Int,
    mode: Int,
  ) {
    inUse = true
    this.decoder = decoder
    wires = decoder.wires
    words = (decoder.size + 63) ushr 6
    slow = mode and ViewPropsDecoder.SLOW_MODE != 0
    objectCount = mode ushr 1
    objectCursor = 0
    nextUnread = 0
    objects = if (objectCount > 0) objectArrays.get() else null

    buf.position = 0
    buf.limit = payloadLength
    ViewPropsStage.releaseFrom(buf, releasedCount)

    var touched = 0L
    if (slow) {
      val masks = takeObject() as LongArray
      for (w in 0 until words) {
        setWords[w] = masks[w]
        resetWords[w] = masks[words + w]
        touched = touched or masks[w] or masks[words + w]
      }
    } else {
      for (w in 0 until words) {
        setWords[w] = buf.getLong()
      }
      for (w in 0 until words) {
        resetWords[w] = buf.getLong()
        touched = touched or setWords[w] or resetWords[w]
      }
    }
    anyTouched = touched != 0L
    java.util.Arrays.fill(changedWords, 0, words, 0L)
  }

  @PublishedApi
  internal fun finish() {
    objects?.fill(null, 0, objectCount)
    objects = null
    decoder = null
    inUse = false
  }

  companion object {
    private const val MASK_WORDS = (ViewPropsDecoder.MAX_PROPS + 63) ushr 6
    private val EMPTY_WIRES = ByteArray(0)

    /**
     * Whether [new] differs from [old]: collections by reference, everything else by value.
     *
     * Every commit decodes a new instance, so a reference check alone marks a prop changed whenever
     * React sends it, also with an equal value: an inline record `{ x: 1 }` is sent on each render,
     * and a reset to the default may find the default already set. `equals` is cheap for strings,
     * boxed numbers, enums and records. Collections are not compared deeply, because that costs
     * O(n); a new one counts as changed. A false "changed" costs one extra update; a false
     * "unchanged" would lose one.
     */
    private fun refChanged(new: Any?, old: Any?): Boolean =
      when {
        new === old -> false
        // A new collection counts as changed; `==` would compare it element by element.
        new is Collection<*> || new is Map<*, *> || new is Array<*> -> true
        // `equals`: a new instance of an equal string, number, enum or record is unchanged.
        else -> new != old
      }

    /** The props of a commit that cross as JNI values, filled by native code, one array per thread. */
    private val objectArrays = ThreadLocal.withInitial { arrayOfNulls<Any?>(ViewPropsDecoder.MAX_PROPS + 1) }

    /** Called from native code: the calling thread's object array, which `decode` clears after use. */
    @JvmStatic
    @CalledFromNative(by = "expo-modules-v2/jni/JViewPropsInput.h")
    fun prepareObjects(): Array<Any?> = objectArrays.get()!!

    private class ThreadInput(val thread: Thread, val input: ViewPropsInput)

    private val inputs = ThreadLocal.withInitial { ViewPropsInput() }

    /**
     * The input of the thread that decoded last. Props are decoded on the JS thread almost always,
     * and this check is cheaper than a `ThreadLocal` lookup.
     */
    @Volatile
    private var last: ThreadInput? = null

    /** The calling thread's input, or a new one when that one is reading already. */
    @PublishedApi
    internal fun acquire(): ViewPropsInput {
      val thread = Thread.currentThread()
      val cached = last
      val input = if (cached != null && cached.thread === thread) {
        cached.input
      } else {
        inputs.get()!!.also { last = ThreadInput(thread, it) }
      }

      return if (input.inUse) {
        ViewPropsInput()
      } else {
        input
      }
    }
  }
}
