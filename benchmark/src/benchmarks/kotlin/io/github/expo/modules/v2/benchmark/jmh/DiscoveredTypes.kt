package io.github.expo.modules.v2.benchmark.jmh

import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.discoveredExpoTypes

/** Every `@ExpoSharedObject`, `@Record` and `@Union` class of the benchmarks. */
private val discovered = discoveredExpoTypes()

/** What a host does at startup: lets the registries look up the benchmarks' annotated classes. */
internal fun registerDiscoveredTypes() {
  ExpoTypes.register(discovered)
}
