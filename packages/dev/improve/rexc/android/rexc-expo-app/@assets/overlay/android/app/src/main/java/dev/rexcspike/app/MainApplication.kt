package dev.rexcspike.app

import android.app.Application
import android.content.res.Configuration

import com.facebook.react.PackageList
import com.facebook.react.ReactApplication
import com.facebook.react.ReactNativeApplicationEntryPoint.loadReactNative
import com.facebook.react.ReactHost
import com.facebook.react.common.ReleaseLevel
import com.facebook.react.defaults.DefaultNewArchitectureEntryPoint

import expo.modules.ApplicationLifecycleDispatcher
import expo.modules.ExpoModulesV2ModuleList
import expo.modules.ExpoReactHostFactory
import dev.improve.rexc.RexcAndroidContext

class MainApplication : Application(), ReactApplication {

  override val reactHost: ReactHost by lazy {
    RexcProbe.reactHostsCreated.incrementAndGet()
    ExpoReactHostFactory.getDefaultReactHost(
      context = applicationContext,
      packageList = PackageList(this).packages
    )
  }

  override fun onCreate() {
    super.onCreate()
    // Rexc: create every @RexcModule class the compiler plugin discovered (no list kept by hand) in
    // the one process-wide context, before React Native loads. Rust can call them from here on;
    // every React host created later serves these same instances.
    RexcAndroidContext.start(this, ExpoModulesV2ModuleList().getModules())
    RexcProbe.boot()

    DefaultNewArchitectureEntryPoint.releaseLevel = try {
      ReleaseLevel.valueOf(BuildConfig.REACT_NATIVE_RELEASE_LEVEL.uppercase())
    } catch (e: IllegalArgumentException) {
      ReleaseLevel.STABLE
    }
    loadReactNative(this)
    ApplicationLifecycleDispatcher.onApplicationCreate(this)
  }

  override fun onConfigurationChanged(newConfig: Configuration) {
    super.onConfigurationChanged(newConfig)
    ApplicationLifecycleDispatcher.onConfigurationChanged(this, newConfig)
  }
}
