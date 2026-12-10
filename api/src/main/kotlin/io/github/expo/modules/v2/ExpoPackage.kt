package io.github.expo.modules.v2

import io.github.expo.modules.v2.modules.ModuleDefinition

/**
 * One npm package's modules and types, as `discoveredExpoPackages()` groups them. Register it with
 * [ModuleRegistry.register][io.github.expo.modules.v2.modules.ModuleRegistry.register], which registers
 * both.
 */
class ExpoPackage(
  /** The definitions of the package's modules, sorted by module class name. */
  val modules: List<ModuleDefinition<*>>,
  /** The package's shared object, record, union and view props classes, looked up by class name when needed. */
  val types: ExpoTypeIndex = ExpoTypeIndex.EMPTY,
)
