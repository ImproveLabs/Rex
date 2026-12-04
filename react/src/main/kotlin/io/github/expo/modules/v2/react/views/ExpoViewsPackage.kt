package io.github.expo.modules.v2.react.views

import com.facebook.react.ReactPackage
import com.facebook.react.ViewManagerOnDemandReactPackage
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.uimanager.ViewManager

class ExpoViewsPackage(
  private val views: List<ExpoViewDefinition<*, *>>,
) : ReactPackage, ViewManagerOnDemandReactPackage {
  private val byName = views.associateBy { it.name }

  init {
    views.forEach { view ->
      ExpoViewRegistry.register(view.name, view.decoder)
    }
  }

  override fun getViewManagerNames(
    reactContext: ReactApplicationContext
  ): Collection<String> {
    return byName.keys
  }

  override fun createViewManager(
    reactContext: ReactApplicationContext,
    viewManagerName: String
  ): ViewManager<*, *>? {
    return byName[viewManagerName]?.let { ExpoViewManager(it) }
  }

  override fun createViewManagers(
    reactContext: ReactApplicationContext
  ): List<ViewManager<*, *>> {
    return views.map { ExpoViewManager(it) }
  }
}
