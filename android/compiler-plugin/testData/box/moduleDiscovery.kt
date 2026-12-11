// FIR_IDENTICAL

// MODULE: producer
// EXPO_PACKAGE_NAME: expo-producer
// FILE: producer.kt
package io.github.expo.modules.v2.testdata.producer

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoSharedObject
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.SharedObject

/** A shared object class no module names: only the producer's type index makes it known. */
@ExpoSharedObject
class Track : SharedObject()

/** Private: only the producer's own code can name it, so its index reaches it from this file. */
@ExpoSharedObject
private class Secret : SharedObject()

/**
 * Compiling an `@ExpoModule` also emits a hint interface into `io.github.expo.modules.v2.hints`,
 * so a later compilation can find this module on its classpath without being told about it.
 */
@ExpoModule
object First : Module() {
    @JS
    fun one(): Int = 1
}

/** A module that is a class rather than an object, and one whose JS name differs from the class. */
@ExpoModule(name = "Renamed")
class Second : Module()

object Outer {
    /** A nested module gets a hint too: the hint's name is derived from the full class name. */
    @ExpoModule
    object Nested : Module()
}

// MODULE: consumer(producer)
// EXPO_PACKAGE_NAME: consumer
// FILE: consumer.kt
package io.github.expo.modules.v2.testdata.consumer

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoSharedObject
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.boxsupport.assertExports
import io.github.expo.modules.v2.boxsupport.slot
import io.github.expo.modules.v2.discoveredExpoPackages
import io.github.expo.modules.v2.discoveredExpoTypes
import io.github.expo.modules.v2.moduleDefinitionOf
import io.github.expo.modules.v2.modules.ModuleDefinition
import io.github.expo.modules.v2.testdata.producer.First
import io.github.expo.modules.v2.testdata.producer.Outer
import io.github.expo.modules.v2.testdata.producer.Second
import io.github.expo.modules.v2.testdata.producer.Track

/** A module declared in the discovering compilation itself is part of the list as well. */
@ExpoModule
object Local : Module()

/** And so is a shared object class declared here. */
@ExpoSharedObject
class LocalItem : SharedObject()

/**
 * The plugin rewrites this call into the map itself: the definitions of the modules the hints on the
 * classpath name, plus every @ExpoModule of this module. Without the rewrite the :api body throws.
 */
private fun discovered(): List<ModuleDefinition<*>> = discoveredExpoPackages().values.flatMap { it.modules }

fun box(): String {
    assertExports(moduleDefinitionOf<First>()) {
        function("one") { returns(slot<Int>()) }
    }
    assertExports(moduleDefinitionOf<Second>()) {}
    assertExports(moduleDefinitionOf<Outer.Nested>()) {}
    assertExports(moduleDefinitionOf<Local>()) {}

    val definitions = discovered()
    // Each is the module's generated definition object, read back from the classpath or made here.
    if (First.`ModuleDefinition$ExpoModulesV2` !in definitions) return "First's definition is not its nested object"
    if (Local.`ModuleDefinition$ExpoModulesV2` !in definitions) return "Local's definition is not its nested object"
    val modules = definitions.map { it.moduleClass }

    val expected = listOf<Class<out Module>>(
        First::class.java,
        Second::class.java,
        Outer.Nested::class.java,
        Local::class.java,
    )
    val missing = expected.filterNot { it in modules }
    if (missing.isNotEmpty()) return "missing: ${missing.map { it.name }} in ${modules.map { it.name }}"

    val unexpected = modules.filterNot { it in expected }
    if (unexpected.isNotEmpty()) return "unexpected: ${unexpected.map { it.name }}"

    if (modules.size != modules.distinct().size) return "duplicates in ${modules.map { it.name }}"

    // Shared object classes come from each compilation's type index, found the same way as hints, and
    // are looked up by the name `Class.getName` gives them - here and from the classpath.
    val sharedObjects = discoveredExpoTypes()
    if (sharedObjects.sharedObjectDefinitionOf(Track::class.java.name) !== Track.`SharedObjectDefinition$ExpoModulesV2`) {
        return "Track: ${sharedObjects.sharedObjectDefinitionOf(Track::class.java.name)}"
    }
    if (sharedObjects.sharedObjectDefinitionOf(LocalItem::class.java.name) !== LocalItem.`SharedObjectDefinition$ExpoModulesV2`) {
        return "LocalItem: ${sharedObjects.sharedObjectDefinitionOf(LocalItem::class.java.name)}"
    }
    if (sharedObjects.sharedObjectDefinitionOf(First::class.java.name) != null) return "a module is not a shared object class"
    // A private class of the producer, which this file cannot name, is found through its index.
    val secret = sharedObjects.sharedObjectDefinitionOf("io.github.expo.modules.v2.testdata.producer.Secret")
    if (secret?.sharedClass?.name != "io.github.expo.modules.v2.testdata.producer.Secret") return "Secret: $secret"
    // Classes get no hint of their own any more: one index per compilation names them all.
    if (runCatching { Class.forName("io.github.expo.modules.v2.hints." + hintNameOf(Track::class.java)) }.isSuccess) {
        return "Track still has a hint of its own"
    }

    // Each compilation's modules are under its own package name.
    val packages = discoveredExpoPackages().mapValues { (_, expoPackage) -> expoPackage.modules.map { it.moduleClass } }
    val expectedPackages = mapOf(
        "consumer" to listOf(Local::class.java),
        "expo-producer" to listOf(First::class.java, Outer.Nested::class.java, Second::class.java),
    )
    if (packages != expectedPackages) return "packages: $packages"

    // Each module on the classpath came through one hint interface: one member naming it, and one
    // whose name records its package.
    val hints = modules
        .filter { it != Local::class.java }
        .map { module -> Class.forName("io.github.expo.modules.v2.hints." + hintNameOf(module)) }
    for (hint in hints) {
        if (!hint.isInterface) return "${hint.name} is not an interface"
        val members = hint.declaredMethods.sortedBy { it.name }
        if (members.map { it.name } != listOf("module", "package_expo_2dproducer")) {
            return "${hint.name} declares ${members.map { it.name }}"
        }
        if (members[0].returnType !in modules) return "${hint.name} names ${members[0].returnType}"
    }

    return "OK"
}

/** Mirrors the compiler plugin's mangling: the dotted class name plus a hash of it. */
private fun hintNameOf(module: Class<*>): String {
    val fqName = module.name.replace('$', '.')
    return fqName.replace('.', '_') + "_" + String.format("%08x", fqName.hashCode())
}
