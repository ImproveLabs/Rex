// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.boxsupport.assertExports
import io.github.expo.modules.v2.boxsupport.slot
import io.github.expo.modules.v2.moduleDefinitionOf

/**
 * The module generator adds its trampolines in the backend only, and fills the definition object the
 * frontend declared. This pins what the rest depends on: the definition is a nested object that
 * overrides `ModuleDefinition`, it creates the module - the object itself, or a new instance - and the
 * module class itself carries no generated definition members.
 *
 * Every value here is a non-null scalar, an `Any` or a JSI-free array - all of which keep their JNI
 * slot - so no trampoline is involved and the bridge calls each method directly.
 */
@ExpoModule
object Direct : Module() {
    @JS
    fun add(a: Int, b: Int): Int = a + b

    @JS
    fun scale(values: DoubleArray, by: Double): Double = values.sum() * by

    @JS
    fun identity(value: Any?): Any? = value

    @JS(name = "renamed")
    fun original(flag: Boolean): Boolean = !flag

    @JS
    fun clear() = Unit

    @JS
    val answer: Int = 42

    @JS
    var count: Int = 1

    // Not annotated, so not exported.
    fun internalHelper(): Int = 0
}

@ExpoModule(name = "Instance")
class DirectInstance : Module() {
    @JS
    fun echo(value: Long): Long = value
}

fun box(): String {
    assertExports(moduleDefinitionOf<Direct>()) {
        function("add") {
            args(slot<Int>(), slot<Int>())
            returns(slot<Int>())
        }
        function("scale") {
            args(slot<DoubleArray>(), slot<Double>())
            returns(slot<Double>())
        }
        function("identity") {
            args(slot<Any?>())
            returns(slot<Any?>())
        }
        function("renamed") {
            args(slot<Boolean>())
            returns(slot<Boolean>())
            method("original")
        }
        function("clear")
        property("answer", slot<Int>()) { constant() }
        property("count", slot<Int>()) { mutable() }
    }
    assertExports(moduleDefinitionOf<DirectInstance>()) {
        function("echo") {
            args(slot<Long>())
            returns(slot<Long>())
        }
    }

    // The definition is the module's nested object, and knows the module without an instance.
    val definition = moduleDefinitionOf<Direct>()
    if (definition !== Direct.`ModuleDefinition$ExpoModulesV2`) return "the definition is not the nested object"
    if (definition.name != "Direct" || definition.moduleClass != Direct::class.java) return "definition names ${definition.name}"
    if (definition.createModule() !== Direct) return "an object module must create itself"
    val instance = moduleDefinitionOf<DirectInstance>()
    if (instance.createModule() === instance.createModule()) return "a class module must create a new instance each time"

    // Nothing describing the module is left on the module class.
    val leftovers = Direct::class.java.declaredMethods.map { it.name }.filter { it.endsWith("\$ExpoModulesV2") }
    if (leftovers.isNotEmpty()) return "the module class still declares $leftovers"

    // A direct export is invoked on the user's own method, so its signature must be untouched.
    Direct::class.java.getDeclaredMethod("add", Int::class.javaPrimitiveType, Int::class.javaPrimitiveType)
    Direct::class.java.getDeclaredMethod("clear")
    Direct::class.java.getDeclaredMethod("getAnswer")
    Direct::class.java.getDeclaredMethod("setCount", Int::class.javaPrimitiveType)
    DirectInstance::class.java.getDeclaredMethod("echo", Long::class.javaPrimitiveType)

    if (Direct::class.java.declaredMethods.any { it.name.contains("__trampoline") }) {
        return "a direct-only module should have no trampolines"
    }

    return "OK"
}
