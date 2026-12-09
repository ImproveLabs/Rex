package io.github.expo.modules.v2.testapp

import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.discoveredExpoTypes

/** Every `@ExpoSharedObject`, `@Record` and `@Union` class of this source set and its classpath. */
private val discovered = discoveredExpoTypes()

/**
 * What a host does at startup: lets the registries look up this source set's shared object, record
 * and union classes when they first need them. Test classes whose modules name one call it first.
 */
internal fun registerDiscoveredTypes() {
  ExpoTypes.register(discovered)
}
