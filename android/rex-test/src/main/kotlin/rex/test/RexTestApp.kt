package rex.test

import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.discoveredExpoModules

/**
 * What this app's compilation discovered. The compiler plugin fills the call in from the module
 * hints of this compilation and of every project on its classpath (here `rex-test-extra`): no list
 * of modules is written anywhere. On v0.3.2 this is the call Expo SDK 59's autolinking makes.
 */
object RexTestApp {
  val modules: List<Class<out Module>> by lazy { discoveredExpoModules() }
}
