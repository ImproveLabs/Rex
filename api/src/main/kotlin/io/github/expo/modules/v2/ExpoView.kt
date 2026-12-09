package io.github.expo.modules.v2

/**
 * Marks a native view of Expo Modules v2. The class implements
 * [NativeView][io.github.expo.modules.v2.views.NativeView] for its
 * [@ViewProps][ViewProps] class, as `ExpoNativeView<P>` does on Android, and has a constructor that
 * takes the platform's context and nothing else:
 *
 * ```kotlin
 * @ExpoView
 * class CardView(context: Context) : ExpoNativeView<CardProps>(context) {
 *   override fun didUpdateProps(diff: PropsDiff<CardProps>) { ... }
 * }
 *
 * @ExpoModule(name = "Cards", views = [CardView::class])
 * class CardsModule : Module()
 * ```
 *
 * A view declared inside its module's class needs no listing:
 *
 * ```kotlin
 * @ExpoModule(name = "Cards")
 * class CardsModule : Module() {
 *   @ExpoView
 *   class CardView(context: Context) : ExpoNativeView<CardProps>(context)
 * }
 * ```
 *
 * The compiler plugin generates the view's
 * [ViewDefinition][io.github.expo.modules.v2.views.ViewDefinition], which creates the view and decodes its props.
 */
@Target(AnnotationTarget.CLASS)
@Retention(AnnotationRetention.BINARY)
annotation class ExpoView(
  /** The name JavaScript reads the view under from its module; the class's simple name by default. */
  val name: String = "",
)
