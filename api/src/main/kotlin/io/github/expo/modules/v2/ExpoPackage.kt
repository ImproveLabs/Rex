package io.github.expo.modules.v2

import io.github.expo.modules.v2.modules.ModuleDefinition

class ExpoPackage(
  /** The definitions of the package's modules, sorted by module class name. */
  val modules: List<ModuleDefinition<*>>,
  /** The package's shared object, record and union classes, looked up by class name when needed. */
  val types: ExpoTypeIndex = ExpoTypeIndex.EMPTY,
)
