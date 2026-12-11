package io.github.expo.modules.v2

/** Every `@ExpoSharedObject`, `@Record` and `@Union` class of these tests. */
private val discovered = discoveredExpoTypes()

/**
 * What a host does at startup: lets the registries look up these tests' annotated classes when they
 * first need them. Nothing registers itself, so every test class that uses one calls this first.
 */
internal fun registerDiscoveredTypes() {
  ExpoTypes.register(discovered)
}
