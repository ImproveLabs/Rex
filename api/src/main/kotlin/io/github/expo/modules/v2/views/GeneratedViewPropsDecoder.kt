package io.github.expo.modules.v2.views

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.cache.Cache
import io.github.expo.modules.v2.ExpoTypes

/**
 * The base of the decoder the compiler plugin generates for a
 * [@ViewProps][io.github.expo.modules.v2.ViewProps] class. The generated code implements
 * [applyTouched], [defaults] and [changedMask]; `discoveredExpoTypes()` indexes the decoder.
 */
abstract class GeneratedViewPropsDecoder<P : Any>(
  /** The `@ViewProps` class. */
  val propsClass: Class<P>,
  vararg props: ViewPropSpec,
) : ViewPropsDecoder<P>(props.asList()) {
  /**
   * Returns a copy of [base] with each prop that [input] sets or resets read from it, in increasing
   * index order.
   */
  protected abstract fun applyTouched(base: P, input: ViewPropsInput): P

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/views/ViewPropsCodec.h")
  protected fun decode(
    baseHandle: Long,
    payloadLength: Int,
    releasedCount: Int,
    mode: Int
  ): Long {
    return stage(
      baseHandle,
      payloadLength,
      releasedCount,
      mode,
      ::applyTouched
    )
  }
}

/** The generated decoders, by their `@ViewProps` class. */
object ViewPropsDecoderRegistry {
  private val byClass = Cache<Class<*>, GeneratedViewPropsDecoder<*>>()

  /** Registers [decoder] for its props class. A generated decoder needs no call: the index has it. */
  fun register(decoder: GeneratedViewPropsDecoder<*>) {
    byClass.put(decoder.propsClass, decoder)
  }

  /**
   * The decoder of [propsClass], or null when it has none. Nothing registers itself: on a miss, the
   * decoder is looked up by class name in the indexes registered with
   * [ExpoTypes][io.github.expo.modules.v2.ExpoTypes] - `discoveredExpoTypes()` - and registered now.
   */
  @Suppress("UNCHECKED_CAST")
  fun <P : Any> decoderFor(propsClass: Class<P>): ViewPropsDecoder<P>? {
    byClass.get(propsClass)?.let { return it as ViewPropsDecoder<P> }
    val decoder = ExpoTypes.viewPropsDecoderOf(propsClass) ?: return null
    register(decoder)
    return decoder as ViewPropsDecoder<P>
  }
}

/**
 * The [ViewPropsDecoder] the compiler plugin generated for the `@ViewProps` class [P]. The plugin
 * replaces the call with the decoder itself, so it needs no registry or index.
 */
fun <P : Any> viewPropsDecoderFor(): ViewPropsDecoder<P> = throw IllegalStateException(
  "viewPropsDecoderFor() was not expanded at compile time. The Expo Modules v2 Kotlin compiler " +
    "plugin rewrites this call into the decoder it generated for the props class; apply the " +
    "`io.github.expo.modules.v2` Gradle plugin to the project that calls it.",
)

/**
 * The [ViewPropsDecoder] of [propsClass]: a registered one, or one looked up in `discoveredExpoTypes()`.
 * See [viewPropsDecoderFor] for a class known at compile time.
 */
fun <P : Any> viewPropsDecoderFor(propsClass: Class<P>): ViewPropsDecoder<P> =
  ViewPropsDecoderRegistry.decoderFor(propsClass)
    ?: throw IllegalArgumentException(
      "${propsClass.name} has no registered ViewPropsDecoder. ${ExpoTypes.REGISTER_HINT}",
    )
