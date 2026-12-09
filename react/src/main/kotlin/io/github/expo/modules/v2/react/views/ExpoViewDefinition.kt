package io.github.expo.modules.v2.react.views

import com.facebook.react.uimanager.ThemedReactContext
import io.github.expo.modules.v2.views.ModuleView
import io.github.expo.modules.v2.views.ViewPropsDecoder

class ExpoViewDefinition<V : ExpoNativeView<P>, P : Any>(
  /** The name React Native knows the view by, such as `ViewManagerAdapter_Cards_CardView`. */
  val name: String,
  val decoder: ViewPropsDecoder<P>,
  val createView: (ThemedReactContext) -> V,
) {
  companion object {
    /** The definition of a view of a registered module, created through the view's generated definition. */
    @Suppress("UNCHECKED_CAST")
    fun of(view: ModuleView): ExpoViewDefinition<*, *> {
      val definition = view.definition
      return ExpoViewDefinition(
        name = view.componentName,
        decoder = definition.decoder as ViewPropsDecoder<Any>,
        createView = { context -> definition.createView(context) as ExpoNativeView<Any> },
      )
    }
  }
}
