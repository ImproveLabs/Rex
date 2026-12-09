package io.github.expo.modules.v2.views

/**
 * A view whose props are [P]: what an [@ExpoView][io.github.expo.modules.v2.ExpoView] class
 * implements. On Android, `ExpoNativeView<P>` implements it.
 */
interface NativeView<P : Any>

/**
 * One [@ExpoView][io.github.expo.modules.v2.ExpoView] class: its name, the decoder of its props, and
 * how to create it. The compiler plugin generates one for each such class, as the nested object
 * `ViewDefinition$ExpoModulesV2`; a module lists them with `@ExpoModule(views = [...])`.
 */
abstract class ViewDefinition(
  /** The name JavaScript reads the view under from its module. */
  val jsName: String,
  /** The decoder of the view's [@ViewProps][io.github.expo.modules.v2.ViewProps] class. */
  val decoder: ViewPropsDecoder<*>,
) {
  /**
   * Creates a view, with the platform's [context]: an `android.content.Context` on Android. Returns a
   * [NativeView] of the props [decoder] decodes.
   */
  abstract fun createView(context: Any): Any

  override fun toString(): String = "ViewDefinition($jsName)"
}

/**
 * A view of a registered module, under the name React Native knows it by. The first view of a module
 * is listed twice: under its own name, and as the module's default view.
 */
class ModuleView(
  /** The name of the module, as JavaScript reads it from `expo.modules`. */
  val moduleName: String,
  val definition: ViewDefinition,
  /** Whether this is the module's default view, which JavaScript reads without a view name. */
  val isDefault: Boolean,
) {
  /** The name of the view's component in React Native. */
  val componentName: String
    get() = componentNameOf(
      moduleName, if (isDefault) {
        null
      } else {
        definition.jsName
      }
    )

  companion object {
    /**
     * The prefix of every component name. It matches iOS and `requireNativeView` in
     * `expo-modules-core`, so JavaScript asks for the same name on both platforms.
     */
    const val COMPONENT_NAME_PREFIX = "ViewManagerAdapter_"

    /** `ViewManagerAdapter_<module>_<view>`, or `ViewManagerAdapter_<module>` for the default view. */
    fun componentNameOf(moduleName: String, viewName: String?): String =
      if (viewName == null) {
        "$COMPONENT_NAME_PREFIX$moduleName"
      } else {
        "$COMPONENT_NAME_PREFIX${moduleName}_$viewName"
      }
  }
}
