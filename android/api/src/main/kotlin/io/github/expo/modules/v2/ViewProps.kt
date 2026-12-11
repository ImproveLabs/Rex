package io.github.expo.modules.v2

/**
 * Marks the props of a native view. Each `val` the class declares is one prop, named after the
 * property, and its initializer is the prop's default:
 *
 * ```kotlin
 * @ViewProps
 * class CardProps {
 *   val title: String = "Untitled"
 *   val radius: Double = 4.0
 *   val shadow: Shadow? = null // a @Record
 * }
 * ```
 *
 * The compiler plugin generates the class's
 * [ViewPropsDecoder][io.github.expo.modules.v2.views.ViewPropsDecoder], which
 * [viewPropsDecoderFor][io.github.expo.modules.v2.views.viewPropsDecoderFor] returns. It builds the
 * props of each commit by copying the previous props and setting only the props the commit changed,
 * so the cost of a commit follows the props that change, not those the class declares.
 *
 * A view starts from `CardProps()`, so the class needs a constructor that takes no arguments. React
 * sends only the props that are set, and a prop that React removes goes back to its value in
 * `CardProps()`.
 *
 * The props objects are shared between the thread that commits them and the UI thread, so the
 * props are `val`s. Only the generated code sets them.
 */
@Target(AnnotationTarget.CLASS)
@Retention(AnnotationRetention.BINARY)
annotation class ViewProps
