package io.github.expo.modules.v2.react.views

import android.content.Context
import android.widget.FrameLayout
import io.github.expo.modules.v2.views.MountedViewProps
import io.github.expo.modules.v2.views.NativeView
import io.github.expo.modules.v2.views.PropsDiff
import io.github.expo.modules.v2.views.ViewPropsDecoder

/**
 * The base of an Android view of Expo Modules v2. Mark a subclass with
 * [@ExpoView][io.github.expo.modules.v2.ExpoView] and give it a constructor that takes only a
 * [Context], and list it in `@ExpoModule(views = [...])`:
 *
 * ```kotlin
 * @ExpoView
 * class CardView(context: Context) : ExpoNativeView<CardProps>(context) {
 *   override fun didUpdateProps(diff: PropsDiff<CardProps>) {
 *     // The compiler plugin turns a lambda that only reads a prop into the prop's index.
 *     if (diff.changed { title }) {
 *       titleView.text = diff.newProps.title
 *     }
 *   }
 * }
 * ```
 */
abstract class ExpoNativeView<P : Any>(
  context: Context
) : FrameLayout(context), NativeView<P> {
  var mountedProps: MountedViewProps<P>? = null
    private set

  /** The current props, or null before the first [didUpdateProps]. */
  val props: P?
    get() = mountedProps?.props

  /**
   * Called on the UI thread when the view gets new props, with what changed since the props it had.
   * The first call has all props, also when React set none of them.
   */
  open fun didUpdateProps(diff: PropsDiff<P>) = Unit

  /**
   * Mounts the props staged under [handle] (0 when the view has none), when they are not the ones the
   * view has. A released handle mounts nothing; a later update brings newer props.
   */
  internal fun mount(handle: Long, decoder: ViewPropsDecoder<P>) {
    decoder.mount(handle, mountedProps)?.let(::apply)
  }

  /** Gives a view that React set none of the props of its defaults, once. */
  internal fun mountInitialIfNeeded(decoder: ViewPropsDecoder<P>) {
    if (mountedProps == null) {
      apply(
        PropsDiff(
          old = null,
          new = decoder.initial(),
          changedProps = decoder.allPropsMask()
        )
      )
    }
  }

  private fun apply(diff: PropsDiff<P>) {
    mountedProps = diff.new
    didUpdateProps(diff)
  }
}
