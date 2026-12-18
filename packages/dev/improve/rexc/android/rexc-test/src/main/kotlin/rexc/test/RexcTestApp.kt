package rexc.test

import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.discoveredExpoModules
import rexc.extra.RexcAndroidMocksModules as ExtraModules

/**
 * The modules this app starts Rexc with: the registration lists rexc-codegen writes from rexc-android-mocks'
 * declarations (REXC.md section 6.6), one per package, so no list of modules is written by hand. `rexc.extra`'s
 * classes live in another Gradle project (`rexc-test-extra`).
 */
object RexcTestApp {
  val modules: List<Class<out Module>> = RexcAndroidMocksModules.modules + ExtraModules.modules

  /** What the compiler plugin's discovery finds in this compilation and its classpath, to check the lists against. */
  internal val discovered: List<Class<out Module>> by lazy { discoveredExpoModules() }
}
