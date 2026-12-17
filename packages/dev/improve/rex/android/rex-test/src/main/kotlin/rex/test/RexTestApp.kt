package rex.test

import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.discoveredExpoModules
import rex.extra.RexAndroidMocksModules as ExtraModules

/**
 * The modules this app starts Rex with: the registration lists rex-codegen writes from rex-android-mocks'
 * declarations (REX.md section 6.6), one per package, so no list of modules is written by hand. `rex.extra`'s
 * classes live in another Gradle project (`rex-test-extra`).
 */
object RexTestApp {
  val modules: List<Class<out Module>> = RexAndroidMocksModules.modules + ExtraModules.modules

  /** What the compiler plugin's discovery finds in this compilation and its classpath, to check the lists against. */
  internal val discovered: List<Class<out Module>> by lazy { discoveredExpoModules() }
}
