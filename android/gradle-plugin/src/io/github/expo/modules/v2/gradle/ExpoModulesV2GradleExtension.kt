package io.github.expo.modules.v2.gradle

import org.gradle.api.model.ObjectFactory
import org.gradle.api.provider.Property
import javax.inject.Inject

/** Configuration entry point for the Expo Modules v2 Gradle plugin, the `expoModulesV2` block. */
open class ExpoModulesV2GradleExtension @Inject constructor(objectFactory: ObjectFactory) {
  /**
   * The package of the modules this project declares, such as the npm package `expo-font`. Passed to
   * the compiler plugin as its `packageName` option, which records it on the modules' hints, so
   * `discoveredExpoPackages()` in an app that depends on this library groups them under it.
   *
   * Nothing sets it by default, and a project that declares modules must: `discoveredExpoPackages()`
   * fails to compile while any module it finds has no package - the calling project's own as well.
   */
  val packageName: Property<String> = objectFactory.property(String::class.java)
}
