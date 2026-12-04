package io.github.expo.modules.v2.react.views

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.react.ExpoModulesV2React
import io.github.expo.modules.v2.views.ViewPropsDecoder

@CalledFromNative(by = "expo-modules-v2-react/views/ExpoViewRegistry.cpp")
object ExpoViewRegistry {
  init {
    ExpoModulesV2React.ensureLoaded()
  }

  /**
   * Adds a component descriptor for [name] to React Native's shared provider registry. It joins the
   * component registries already built from it as well, so a view type can be registered before or
   * after the first surface starts. Registering a name again does nothing.
   */
  fun register(
    name: String,
    decoder: ViewPropsDecoder<*>
  ) {
    nativeRegister(name, decoder)
  }

  @JvmStatic
  private external fun nativeRegister(name: String, decoder: Any)
}
