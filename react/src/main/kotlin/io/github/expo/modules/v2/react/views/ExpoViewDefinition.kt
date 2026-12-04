package io.github.expo.modules.v2.react.views

import com.facebook.react.uimanager.ThemedReactContext
import io.github.expo.modules.v2.views.ViewPropsDecoder

class ExpoViewDefinition<V : ExpoNativeView<P>, P : Any>(
  val name: String,
  val decoder: ViewPropsDecoder<P>,
  val createView: (ThemedReactContext) -> V,
)
