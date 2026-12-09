package io.github.expo.modules.v2.benchmark

import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.discoveredExpoTypes

/** Every `@ExpoSharedObject`, `@Record` and `@Union` class of the benchmark harnesses. */
private val discovered = discoveredExpoTypes()

/** What a host does at startup: lets the registries look up the harnesses' annotated classes. */
fun registerDiscoveredTypes() {
  ExpoTypes.register(discovered)
}
