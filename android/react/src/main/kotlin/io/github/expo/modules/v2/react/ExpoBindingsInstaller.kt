package io.github.expo.modules.v2.react

import com.facebook.jni.HybridData
import com.facebook.proguard.annotations.DoNotStrip
import com.facebook.react.runtime.BindingsInstaller
import io.github.expo.kolibri.CalledFromNative

/**
 * Hands Expo Modules v2 the `jsi::Runtime` of a bridgeless React Native host before its bundle runs.
 * Pass it as the `bindingsInstaller` of the host's `ReactHostDelegate` (`getDefaultReactHost` takes
 * one).
 *
 * On the JS thread, once the runtime exists and before the bundle is evaluated, React Native runs the
 * native install function, which calls [install] with the runtime's address: attach a [ReactRuntime]
 * there with [ReactRuntime.attach]. Modules are then in `expo.modules` before any JavaScript of the
 * app runs.
 */
@DoNotStrip
@CalledFromNative(by = "expo-modules-v2-react/ExpoBindingsInstaller.cpp")
class ExpoBindingsInstaller(
  install: (runtimePointer: Long) -> Unit,
) : BindingsInstaller(HybridData().also { initHybrid(it, install) }) {
  private companion object {
    init {
      ExpoModulesV2React.ensureLoaded()
    }

    /** Makes [hybridData] own the C++ installer, which keeps [install] to call. */
    @JvmStatic
    external fun initHybrid(hybridData: HybridData, install: (runtimePointer: Long) -> Unit)

    @JvmStatic
    @DoNotStrip
    @Suppress("unused") // From native, on the JS thread.
    fun onInstall(install: (runtimePointer: Long) -> Unit, runtimePointer: Long) = install(runtimePointer)
  }
}
