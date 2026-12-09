package io.github.expo.modules.v2.sharedobjects

import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.modules.ModuleBuilder

/**
 * One [@ExpoSharedObject][io.github.expo.modules.v2.ExpoSharedObject] class: its name and its exports.
 *
 * The compiler plugin generates one for each such class, as the nested object
 * `SharedObjectDefinition$ExpoModulesV2`. Nothing registers it by itself: `discoveredExpoTypes()`
 * indexes it by class name, and [SharedObjectRegistry] looks it up there the first time it needs the
 * class.
 */
abstract class SharedObjectDefinition(
  /** The shared object's class. */
  val sharedClass: Class<out SharedObject>,
  /** The name JavaScript reaches the class under. */
  val jsName: String,
  /**
   * Whether the class overrides [SharedObject.getAdditionalMemoryPressure]. One that does not always
   * reports 0, so the native side skips asking each of its instances.
   */
  val reportsMemoryPressure: Boolean,
) {
  /** Declares the class's exports on [builder]. */
  abstract fun define(builder: ModuleBuilder)

  override fun toString(): String = "SharedObjectDefinition($jsName)"
}
