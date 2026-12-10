package io.github.expo.modules.v2

import io.github.expo.modules.v2.modules.ModuleDefinition

/**
 * One npm package's modules, as `discoveredExpoPackages()` groups them. Register it with
 * [ModuleRegistry.register][io.github.expo.modules.v2.modules.ModuleRegistry.register].
 *
 * It carries no types: a package's modules may use shared objects, records and unions declared in the
 * packages it depends on, so a package's own classes are never enough. Register `discoveredExpoTypes()`
 * with [ExpoTypes.register] once at startup instead.
 */
class ExpoPackage(
  /** The definitions of the package's modules, sorted by module class name. */
  val modules: List<ModuleDefinition<*>>,
)
