package io.github.expo.modules.v2.sharedobjects

import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.modules.ModuleBuilder

/**
 * One [@ExpoSharedObject][io.github.expo.modules.v2.ExpoSharedObject] class: its name and its exports.
 *
 * The compiler plugin generates one for each such class, as the nested object
 * `SharedObjectDefinition$ExpoModulesV2`. Nothing registers it by itself: `discoveredExpoTypes()`
 * indexes it by class name, and [ExpoTypes][io.github.expo.modules.v2.ExpoTypes] looks it up there
 * the first time it needs the class. One written by hand - see [sharedObjectDefinition] - goes in an
 * [ExpoTypeIndex.of][io.github.expo.modules.v2.ExpoTypeIndex.of] the same way.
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

/**
 * The definition of [sharedClass] described by hand, named [jsName] in JavaScript. [build] runs when
 * JavaScript first needs the class, as a generated definition's `define` does, so it may name any shared
 * class in an index. Nothing checks whether the class overrides
 * [SharedObject.getAdditionalMemoryPressure], so by default each instance is asked.
 */
fun sharedObjectDefinition(
  jsName: String,
  sharedClass: Class<out SharedObject>,
  reportsMemoryPressure: Boolean = true,
  build: ModuleBuilder.() -> Unit = {},
): SharedObjectDefinition = object : SharedObjectDefinition(sharedClass, jsName, reportsMemoryPressure) {
  override fun define(builder: ModuleBuilder) = builder.build()
}
