package rexc.device

import io.github.expo.modules.v2.Module
import rexc.test.RexcTestApp
import dev.improve.rexc.extra.RexcAndroidMocksModules as AndroidLibraryModules

/** rexc-test's modules and those of the Android library (`rexc-android-extra`), from their generated lists. */
object RexcDeviceApp {
  val modules: List<Class<out Module>> = RexcTestApp.modules + AndroidLibraryModules.modules
}
