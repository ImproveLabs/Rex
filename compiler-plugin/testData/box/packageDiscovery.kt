// FIR_IDENTICAL

// MODULE: font
// EXPO_PACKAGE_NAME: expo-font
// FILE: font.kt
package io.github.expo.modules.v2.testdata.font

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoSharedObject
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.SharedObject

/** A package's types are not grouped under it: `discoveredExpoTypes()` indexes them. */
@ExpoSharedObject
class Font : SharedObject()

/**
 * This compilation gets the package `expo-font` in a `packageName` option and records it on the hints
 * of these modules; the discovering compilation groups them under it.
 */
@ExpoModule
object FontUtils : Module()

@ExpoModule
object FontLoader : Module()

// MODULE: ui
// EXPO_PACKAGE_NAME: @expo/ui
// FILE: ui.kt
package io.github.expo.modules.v2.testdata.ui

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.Module

/** A scoped npm package name stays as it is. */
@ExpoModule
object Ui : Module()

// MODULE: app(font, ui)
// EXPO_PACKAGE_NAME: app
// FILE: app.kt
package io.github.expo.modules.v2.testdata.app

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoPackage
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.discoveredExpoPackages
import io.github.expo.modules.v2.discoveredExpoTypes
import io.github.expo.modules.v2.testdata.font.Font
import io.github.expo.modules.v2.testdata.font.FontLoader
import io.github.expo.modules.v2.testdata.font.FontUtils
import io.github.expo.modules.v2.testdata.ui.Ui

/** A module of the discovering compilation itself is under that compilation's package. */
@ExpoModule
object Local : Module()

private fun packages(): Map<String, ExpoPackage> = discoveredExpoPackages()

private fun types() = discoveredExpoTypes()

fun box(): String {
    val packages = packages()

    // Packages sorted by name, and the modules of each package by class name.
    val expected = listOf<Pair<String, List<Class<out Module>>>>(
        "@expo/ui" to listOf(Ui::class.java),
        "app" to listOf(Local::class.java),
        "expo-font" to listOf(FontLoader::class.java, FontUtils::class.java),
    )
    val actual = packages.map { (name, expoPackage) -> name to expoPackage.modules.map { it.moduleClass } }
    if (actual != expected) {
        return "packages: ${actual.map { (name, modules) -> name to modules.map { it.simpleName } }}"
    }

    // A package's shared object classes are in the index of every type on the classpath.
    if (types().sharedObjectDefinitionOf(Font::class.java.name) !== Font.`SharedObjectDefinition$ExpoModulesV2`) {
        return "discoveredExpoTypes() does not index Font"
    }

    return "OK"
}
