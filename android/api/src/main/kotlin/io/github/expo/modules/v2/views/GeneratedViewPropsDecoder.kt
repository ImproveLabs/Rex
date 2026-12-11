package io.github.expo.modules.v2.views

import io.github.expo.kolibri.CalledFromNative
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
 * The [ViewPropsDecoder] of [propsClass], looked up in the indexes registered with [ExpoTypes].
 * See [viewPropsDecoderFor] for a class known at compile time.
 */
@Suppress("UNCHECKED_CAST")
fun <P : Any> viewPropsDecoderFor(propsClass: Class<P>): ViewPropsDecoder<P> =
  ExpoTypes.viewPropsDecoderOf(propsClass) as ViewPropsDecoder<P>?
    ?: throw IllegalArgumentException(
      "${propsClass.name} has no registered ViewPropsDecoder. ${ExpoTypes.REGISTER_HINT}",
    )
