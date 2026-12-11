package io.github.expo.modules.v2

import io.github.expo.modules.v2.modules.ModuleBuilder
import io.github.expo.modules.v2.views.ViewType

abstract class Module : ExpoObject() {
  open fun `define$ExpoModulesV2`(builder: ModuleBuilder): String? = null

  open fun `name$ExpoModulesV2`(): String? = null

  /** Rex: the module's `@Rex` member table, stamped by the compiler plugin on a `@RexModule`. */
  open fun `rex$ExpoModulesV2`(): String? = null

  open fun `views$ExpoModulesV2`(): List<ViewType> = emptyList()

  open fun onDestroy() = Unit
}
