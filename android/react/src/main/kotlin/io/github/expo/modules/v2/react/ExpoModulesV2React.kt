package io.github.expo.modules.v2.react

import io.github.expo.modules.v2.core.ExpoModulesV2

/**
 * Loads the Android bridge library.
 *
 * The desktop build splits the stack in two - `libexpo-modules-v2` (bridge) and `libexpo-hermes`
 * (engine) - because it has to create a VM. On Android there is no engine to ship: React Native's
 * process already holds the runtime and `libjsi.so`, so everything the port needs is in the single
 * `libexpo-modules-v2.so` the consuming app builds, which is the library [ExpoModulesV2.load]
 * asks for.
 */
object ExpoModulesV2React {
  fun ensureLoaded() {
    ExpoModulesV2.load()
    // Rex: when Rex started first (Application.onCreate), kolibri already lives in librex-core and
    // the call above was a no-op, so the JSI bridge would never load. A React host needs it: load it
    // here, the first time one attaches. A no-op when the line above loaded it.
    System.loadLibrary("expo-modules-v2")
  }
}
