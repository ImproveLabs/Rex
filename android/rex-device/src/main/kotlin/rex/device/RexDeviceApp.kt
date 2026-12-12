package rex.device

import io.github.expo.modules.v2.Module
import rex.test.RexTestApp
import dev.improve.rex.extra.RexAndroidMocksModules as AndroidLibraryModules

/** rex-test's modules and those of the Android library (`rex-android-extra`), from their generated lists. */
object RexDeviceApp {
  val modules: List<Class<out Module>> = RexTestApp.modules + AndroidLibraryModules.modules
}
