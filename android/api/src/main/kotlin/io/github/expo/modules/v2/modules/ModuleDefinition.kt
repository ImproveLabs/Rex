package io.github.expo.modules.v2.modules

import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.views.ViewDefinition

/**
 * One [@ExpoModule][io.github.expo.modules.v2.ExpoModule] class: its name, how to create it, its views
 * and its exports - everything the registry needs before, or without, an instance of the module.
 *
 * The compiler plugin generates one for each such class, as the nested object
 * `ModuleDefinition$ExpoModulesV2`. `discoveredExpoPackages()` lists them by package, and
 * [moduleDefinitionOf][io.github.expo.modules.v2.moduleDefinitionOf] names one.
 */
abstract class ModuleDefinition<M : Module>(
  /** The module's class. */
  val moduleClass: Class<M>,
  /** The name JavaScript reaches the module under in `expo.modules`. */
  val name: String,
) {
  /** Creates the module: its no-argument constructor, or the object itself. */
  abstract fun createModule(): M

  /** The module's views, the default one first. */
  open fun views(): List<ViewDefinition> = emptyList()

  /** Declares the module's exports on [builder]. The registry calls it when JavaScript first reads the module. */
  abstract fun define(builder: ModuleBuilder)

  override fun toString(): String = "ModuleDefinition($name)"
}
