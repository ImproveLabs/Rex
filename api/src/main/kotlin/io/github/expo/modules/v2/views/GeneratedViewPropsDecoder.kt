package io.github.expo.modules.v2.views

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.cache.Cache
import io.github.expo.modules.v2.loader.ExpoClassLoader

/**
 * The base of the decoder the compiler plugin generates for a
 * [@ViewProps][io.github.expo.modules.v2.ViewProps] class. The generated code implements
 * [applyTouched], [defaults] and [changedMask], and registers the decoder when it is created.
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

  /** Called by a generated decoder once it is fully created. */
  fun register(decoder: GeneratedViewPropsDecoder<*>) {
    byClass.put(decoder.propsClass, decoder)
  }

  /**
   * The decoder of [propsClass], or null when it has none. The decoder is created when its props
   * class is initialized, so a miss initializes the class once and looks again.
   */
  @Suppress("UNCHECKED_CAST")
  fun <P : Any> decoderFor(propsClass: Class<P>): ViewPropsDecoder<P>? {
    byClass.get(propsClass)?.let { return it as ViewPropsDecoder<P> }
    ExpoClassLoader.loadAndInitializeClass(propsClass)
    return byClass.get(propsClass) as ViewPropsDecoder<P>?
  }
}

/**
 * The [ViewPropsDecoder] the compiler plugin generated for [P].
 *
 * @throws IllegalArgumentException when [P] has no generated decoder: the class is missing
 *   `@io.github.expo.modules.v2.ViewProps`, or the module that declares it was built without the
 *   Expo Modules Gradle plugin.
 */
inline fun <reified P : Any> viewPropsDecoderFor(): ViewPropsDecoder<P> = viewPropsDecoderFor(P::class.java)

/** The [ViewPropsDecoder] generated for [propsClass]. See the reified [viewPropsDecoderFor]. */
fun <P : Any> viewPropsDecoderFor(propsClass: Class<P>): ViewPropsDecoder<P> =
  ViewPropsDecoderRegistry.decoderFor(propsClass)
    ?: throw IllegalArgumentException(
      "${propsClass.name} has no ViewPropsDecoder - annotate it with @io.github.expo.modules.v2.ViewProps",
    )
