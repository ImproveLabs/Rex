package io.github.expo.modules.v2.views

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.kolibri.binary.BinaryBuffer
import io.github.expo.modules.v2.binary.newSharedView
import io.github.expo.modules.v2.logging.platformLogger
import io.github.expo.modules.v2.types.AnyType
import io.github.expo.modules.v2.types.CppType
import io.github.expo.modules.v2.types.TypeCodesWriter
import java.nio.BufferOverflowException
import kotlin.reflect.KProperty1

class ViewPropSpec(
  val name: String,
  val type: AnyType
)

/**
 * Describes the props of one view type, and builds its immutable props objects [P].
 *
 * The compiler plugin generates one for each [@ViewProps][io.github.expo.modules.v2.ViewProps]
 * class, on [GeneratedViewPropsDecoder]; [viewPropsDecoderFor] returns it. The native codec
 * (`expo-modules-v2/views/ViewPropsCodec.h`) converts the props each commit sets, with the types
 * from [props], and calls the decoder's `decode` method on the committing thread.
 * That builds the new props object on top of the previous one, finds which props changed and keeps
 * both in [ViewPropsStage]. The UI thread then only looks the object up ([mount]).
 *
 * `decode` has the same four parameters for every view; the props themselves are in the bridge
 * buffer, so a view of 1,000 props costs no more to call than one of 8. Native code looks it up by
 * name and JNI signature.
 *
 * For a `@ViewProps` class, each prop is a field that only the generated code sets. A commit clones
 * the props it is built on and sets only the props it touched, so its cost follows the props that
 * change, not those the view declares, and a view of any size fits (a constructor taking every prop
 * would hit the JVM's 255 parameter slots at ~120 `Double`s). For
 *
 * ```
 * @ViewProps
 * class CardProps {
 *   val title: String = "Untitled"
 *   val radius: Double = 4.0
 *   val shadow: Shadow = Shadow.NONE // a @Record
 * }
 * ```
 *
 * the plugin makes `CardProps` `Cloneable`, its prop fields not final, and generates the equivalent of:
 *
 * ```
 * // In CardProps, one static field per prop type that has no shared descriptor, as for functions:
 * private val type$0: TypeDescriptor = TypeDescriptor.Simple(Shadow::class.java, false, RecordConverterFactory)
 *
 * fun applyTouched$ExpoModulesV2(input: ViewPropsInput, defaults: CardProps): CardProps {
 *   val next = super.clone() as CardProps
 *   var i = input.nextTouched(0)
 *   while (i >= 0) {
 *     when (i) {
 *       0 -> next.title = input.bufferedString(0, title, defaults.title)
 *       1 -> next.radius = input.double(1, radius, defaults.radius)
 *       2 -> next.shadow = input.buffered(2, shadow, defaults.shadow, type$0)
 *     }
 *     i = input.nextTouched(i + 1)
 *   }
 *   return next
 * }
 *
 * // The decoder, on GeneratedViewPropsDecoder, whose `decode` calls `applyTouched` through [stage]:
 * override fun applyTouched(base: CardProps, input: ViewPropsInput) =
 *   base.applyTouched$ExpoModulesV2(input, defaults)
 * ```
 *
 * Any props class works, a data class included, as long as its props are read in increasing index
 * order; one that isn't read is skipped.
 *
 * One decoder serves every view of its type, on any thread, so implementations must be stateless.
 */
@CalledFromNative(by = "expo-modules-v2/views/ViewPropsCodec.h")
abstract class ViewPropsDecoder<P : Any>(val props: List<ViewPropSpec>) {
  init {
    require(props.size <= MAX_PROPS) {
      "A view has at most $MAX_PROPS props; this one declares ${props.size}"
    }
    require(props.map { it.name }.toSet().size == props.size) { "Prop names must be unique" }
  }

  /** How many props the view declares. */
  val size: Int get() = props.size

  /**
   * How each prop crosses, by prop index: one of the `WIRE_` constants. MUST agree with `wireOf` in
   * `ViewPropsCodec.cpp`: a buffered type is buffered, a scalar is raw (nullable or not), the rest are objects.
   */
  internal val wires: ByteArray =
    ByteArray(props.size) { index ->
      val type = props[index].type
      if (type.useBuffer) {
        return@ByteArray WIRE_BUFFERED
      }
      val codes = TypeCodesWriter()
      type.writeTypeCodes(codes)
      val head = codes[0]
      // A nullable scalar is raw too: null crosses as a reset, never as a value.
      when (head and 0xFF) {
        CppType.BOOLEAN.code -> WIRE_BOOLEAN
        CppType.INT.code -> WIRE_INT
        CppType.LONG.code -> WIRE_LONG
        CppType.FLOAT.code -> WIRE_FLOAT
        CppType.DOUBLE.code -> WIRE_DOUBLE
        else -> WIRE_OBJECT
      }
    }

  /** The props a view starts from. React sends only the props that are set. */
  abstract fun defaults(): P

  /**
   * Adds to [out] the props that differ between [old] and [new]. Unchanged props share their values
   * between the two objects, so a reference check is enough for objects.
   *
   * Only a mount that skipped a commit needs it: `decode` finds the props each commit changed.
   */
  abstract fun changedMask(old: P, new: P, out: PropsMask)

  /**
   * The body of `decode`: builds the props of one commit with [decode] on top of the props staged
   * under [baseHandle] (the defaults when it is 0), keeps them and returns their handle.
   *
   * Returns 0 when the commit changes no prop, or when anything throws: the props then keep those of
   * [baseHandle]. A prop that fails to convert fails alone (see [ViewPropsInput]).
   *
   * A `decode` method that does not use it must not throw either: native code does not check for a
   * pending Java exception after the call.
   */
  protected inline fun stage(
    baseHandle: Long,
    payloadLength: Int,
    releasedCount: Int,
    mode: Int,
    decode: (base: P, input: ViewPropsInput) -> P,
  ): Long {
    val input = ViewPropsInput.acquire()
    try {
      input.begin(this, payloadLength, releasedCount, mode)
      if (!input.anyTouched) {
        return 0L
      }
      val props = decode(baseOf(baseHandle), input)
      if (!input.anyChanged) {
        return 0L
      }
      return ViewPropsStage.put(props, baseHandle, input.changedWords, input.wordCount)
    } catch (error: Throwable) {
      // Native code does not check for a pending Java exception after `decode` (see
      // `ViewPropsCodec::stagePresent`), so nothing may leave it.
      reportFailure(error)
      return 0L
    } finally {
      input.finish()
    }
  }

  /** The props staged under [handle]. The Fabric props that carry it own it until the commit ends. */
  @PublishedApi
  @Suppress("UNCHECKED_CAST")
  internal fun baseOf(handle: Long): P =
    if (handle == 0L) {
      defaults()
    } else {
      ViewPropsStage.get(handle) as P? ?: defaults()
    }

  @PublishedApi
  internal fun reportFailure(error: Throwable) {
    platformLogger.error("Props of ${javaClass.name} were not applied", error)
  }

  /** The index of the prop named [name], or -1. */
  fun indexOf(name: String): Int = props.indexOfFirst { it.name == name }

  /** The props of a view that React set none of. */
  fun initial(): MountedViewProps<P> = MountedViewProps(this, defaults(), 0L)

  /**
   * Mounts the props staged under [handle] on top of [mounted], the props the view has (null for a new
   * view). Every commit sends the handle of the view's props, changed or not; the handle the view has
   * is skipped.
   *
   * The changed props come from the commit that staged [handle] when it was built on the props the
   * view has, the usual case; only a view that skipped a commit compares its props.
   *
   * Returns null when there is nothing to do: the view has these props, none of them differs, or the
   * handle was released. A handle is released when a later commit replaced its props; that commit's
   * mount item carries the newer handle.
   */
  fun mount(handle: Long, mounted: MountedViewProps<P>?): PropsDiff<P>? {
    if (handle == 0L || (mounted != null && handle == mounted.handle)) {
      return null
    }
    val entry = ViewPropsStage.entry(handle) ?: return null
    @Suppress("UNCHECKED_CAST")
    val props = entry.props as P
    // The first props of a view are all new to it, set by React or not.
    val changed = when {
      mounted == null -> allPropsMask()
      entry.base == mounted.handle && entry.hasChanged -> entry.changedMask(size)
      else -> PropsMask(size).also { changedMask(mounted.props, props, it) }
    }
    if (changed.isEmpty) {
      return null
    }
    return PropsDiff(mounted, MountedViewProps(this, props, handle), changed)
  }

  fun allPropsMask(): PropsMask = PropsMask.all(props.size)

  /**
   * Writes the prop names and types into the shared bridge buffer, in the order native code indexes
   * them: `count: i32, count x { name: string, typeCodes: intArray }`. Returns the payload's length.
   */
  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/views/ViewPropsCodec.h")
  private fun encodeSpec(): Int {
    val buf = BinaryBuffer.newSharedView()
    val codes = TypeCodesWriter()
    try {
      buf.putInt(props.size)
      for (prop in props) {
        buf.putString(prop.name)
        codes.reset()
        prop.type.writeTypeCodes(codes)
        codes.writeTo(buf)
      }
    } catch (overflow: BufferOverflowException) {
      throw IllegalArgumentException("The view's props do not fit in the bridge buffer", overflow)
    }
    return buf.position
  }

  companion object {
    /** The most props a view may declare. MUST match `kMaxViewProps` in `Config.h`. */
    const val MAX_PROPS = 1024

    /** The `mode` bit of a commit whose props are all in the object array. */
    const val SLOW_MODE = 1

    internal const val WIRE_BOOLEAN: Byte = 0
    internal const val WIRE_INT: Byte = 1
    internal const val WIRE_LONG: Byte = 2
    internal const val WIRE_FLOAT: Byte = 3
    internal const val WIRE_DOUBLE: Byte = 4
    internal const val WIRE_BUFFERED: Byte = 5
    internal const val WIRE_OBJECT: Byte = 6
  }
}

/** The props a view has mounted, and the handle they were staged under (0 for the defaults). */
class MountedViewProps<P : Any> internal constructor(
  val decoder: ViewPropsDecoder<P>,
  val props: P,
  /** A later commit that sends this handle again is skipped. */
  internal val handle: Long,
)

/** What a view gets on each update: the props before and after, and what changed. */
class PropsDiff<P : Any>(
  val old: MountedViewProps<P>?,
  val new: MountedViewProps<P>,
  /** The changed props. All props on a view's first update. */
  val changedProps: PropsMask,
) {
  val isInitial: Boolean get() = old == null

  val newProps: P get() = new.props

  val oldProps: P? get() = old?.props

  fun changed(index: Int): Boolean = index in changedProps

  /**
   * Whether [prop] changed, for example `diff.changed(CardProps::title)`.
   *
   * The compiler plugin turns a call with a property reference into [changed] with the prop's index,
   * so it costs one bit test. A call it can't resolve, such as one whose props class is in another
   * module or whose reference is in a variable, finds the prop by name at run time.
   */
  fun changed(prop: KProperty1<P, *>): Boolean = changed(prop.name)

  /**
   * Whether the prop that [prop] reads changed, for example `diff.changed { title }`.
   *
   * The compiler plugin turns a lambda that only reads one prop into [changed] with the prop's index,
   * so the lambda is never created or called. Any other lambda is called on the old and the new props,
   * and the results are compared with `==`: one that does more, such as `{ title.length }`, one held
   * in a variable, or one that reads a props class from another module. On a view's first update it
   * is always true.
   */
  fun changed(prop: P.() -> Any?): Boolean {
    val oldProps = old?.props ?: return true
    return oldProps.prop() != newProps.prop()
  }

  /** Whether the prop named [name] changed. Prefer the property reference overload, which needs no lookup. */
  fun changed(name: String): Boolean {
    val index = new.decoder.indexOf(name)
    require(index >= 0) { "No prop named '$name'" }
    return changed(index)
  }

  /** The names of the changed props, in declaration order. */
  val changedNames: List<String>
    get() = new.decoder.props.filterIndexed { index, _ -> changed(index) }.map { it.name }
}
