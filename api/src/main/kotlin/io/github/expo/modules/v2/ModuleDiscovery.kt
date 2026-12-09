package io.github.expo.modules.v2

import io.github.expo.modules.v2.modules.ModuleDefinition

fun discoveredExpoModules(): List<ModuleDefinition<*>> = throw IllegalStateException(
  "discoveredExpoModules() was not expanded at compile time, so this build has no list of Expo " +
    "modules. The Expo Modules v2 Kotlin compiler plugin rewrites this call into the definitions of " +
    "the modules it finds on the compile classpath; apply the `io.github.expo.modules.v2` Gradle " +
    "plugin to the project that calls it.",
)

fun discoveredExpoTypes(): ExpoTypeIndex = throw IllegalStateException(
  "discoveredExpoTypes() was not expanded at compile time, so this build has no index of shared " +
    "object, record and union classes. The Expo Modules v2 Kotlin compiler plugin rewrites this call " +
    "into the classes it finds on the compile classpath; apply the `io.github.expo.modules.v2` Gradle " +
    "plugin to the project that calls it.",
)

fun discoveredExpoPackages(): Map<String, ExpoPackage> = throw IllegalStateException(
  "discoveredExpoPackages() was not expanded at compile time, so this build has no list of Expo " +
    "packages. The Expo Modules v2 Kotlin compiler plugin rewrites this call into the modules it " +
    "finds on the compile classpath, grouped by the package each was built with; apply the " +
    "`io.github.expo.modules.v2` Gradle plugin to the project that calls it.",
)

/**
 * The definition the compiler plugin generated for the [@ExpoModule][ExpoModule] class [T]: its name,
 * views and exports, and how to create it. Register it with
 * [ModuleRegistry.register][io.github.expo.modules.v2.modules.ModuleRegistry.register].
 */
fun <T : Module> moduleDefinitionOf(): ModuleDefinition<T> = throw IllegalStateException(
  "moduleDefinitionOf() was not expanded at compile time. The Expo Modules v2 Kotlin compiler plugin " +
    "rewrites this call into the definition it generated for the module; apply the " +
    "`io.github.expo.modules.v2` Gradle plugin to the project that calls it.",
)
