package dev.rexcspike.app

import android.app.Application
import com.facebook.react.PackageList
import com.facebook.react.ReactHost
import com.facebook.react.ReactPackage
import com.facebook.react.bridge.JSBundleLoader
import com.facebook.react.common.annotations.UnstableReactNativeAPI
import com.facebook.react.defaults.DefaultComponentsRegistry
import com.facebook.react.defaults.DefaultTurboModuleManagerDelegate
import com.facebook.react.fabric.ComponentFactory
import com.facebook.react.runtime.BindingsInstaller
import com.facebook.react.runtime.JSRuntimeFactory
import com.facebook.react.runtime.ReactHostDelegate
import com.facebook.react.runtime.ReactHostImpl
import com.facebook.react.runtime.hermes.HermesInstance
import expo.modules.v2.ExpoModulesV2ViewsPackage
import java.util.concurrent.CopyOnWriteArrayList

/**
 * React hosts with no Activity and no surface: Hermes loads the embedded bundle, the JS entry runs
 * (and with it the Rexc harness), nothing is shown. Each call makes an independent host, so two can
 * be alive at once. Dev support is off, so no Metro is needed in either build type.
 */
@OptIn(UnstableReactNativeAPI::class)
object HeadlessReactHosts {
  val errors = CopyOnWriteArrayList<String>()

  fun create(application: Application): ReactHost {
    RexcProbe.reactHostsCreated.incrementAndGet()
    val delegate = object : ReactHostDelegate {
      override val jsMainModulePath: String = "index"
      override val bindingsInstaller: BindingsInstaller? = null
      override val reactPackages: List<ReactPackage> =
        PackageList(application).packages + ExpoModulesV2ViewsPackage()
      override val jsRuntimeFactory: JSRuntimeFactory = HermesInstance()
      override val jsBundleLoader: JSBundleLoader =
        JSBundleLoader.createAssetLoader(application, "assets://index.android.bundle", true)
      override val turboModuleManagerDelegateBuilder = DefaultTurboModuleManagerDelegate.Builder()

      override fun handleInstanceException(error: Exception) {
        errors += error.toString()
      }
    }
    val componentFactory = ComponentFactory()
    DefaultComponentsRegistry.register(componentFactory)
    return ReactHostImpl(
      application,
      delegate,
      componentFactory,
      allowPackagerServerAccess = false,
      useDevSupport = false,
    )
  }
}
