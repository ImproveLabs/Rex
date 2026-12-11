package io.github.expo.modules.v2.react.views

import com.facebook.react.ReactPackage
import com.facebook.react.ViewManagerOnDemandReactPackage
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.uimanager.ViewManager
import io.github.expo.modules.v2.modules.ModuleRegistry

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

  companion object {
    /**
     * The views of the modules registered in [registry], from their `@ExpoModule(views = [...])`.
     * Register the modules first: the package registers their views with React Native when it is
     * created, and React Native has to know them before the first surface starts.
     */
    fun of(registry: ModuleRegistry): ExpoViewsPackage =
      ExpoViewsPackage(registry.views().map { ExpoViewDefinition.of(it) })
  }

  override fun createViewManagers(
    reactContext: ReactApplicationContext
  ): List<ViewManager<*, *>> {
    return views.map { ExpoViewManager(it) }
  }
}
