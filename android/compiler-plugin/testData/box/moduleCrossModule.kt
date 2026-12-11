// FIR_IDENTICAL

// MODULE: producer
// FILE: producer.kt
package io.github.expo.modules.v2.testdata.producer

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.Module

@Record
data class Shared(val n: Int, val label: String?)

/**
 * The registration and every trampoline land in this module's class file, so the consumer below
 * registers it without a plugin run of its own - the same property the record half relies on.
 */
@ExpoModule(name = "Producer")
object ProducerModule : Module() {
    @JS
    fun bump(value: Shared): Shared = Shared(value.n + 1, value.label)

    @JS
    fun name(prefix: String): String = "$prefix!"

    @JS
    var count: Int = 1
}

// MODULE: consumer(producer)
// FILE: consumer.kt
package io.github.expo.modules.v2.testdata.consumer

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.boxsupport.assertExports
import io.github.expo.modules.v2.boxsupport.buffered
import io.github.expo.modules.v2.boxsupport.slot
import io.github.expo.modules.v2.discoveredExpoTypes
import io.github.expo.modules.v2.moduleDefinitionOf
import io.github.expo.modules.v2.testdata.producer.ProducerModule
import io.github.expo.modules.v2.testdata.producer.Shared

/** A module in this module whose signature names a record from the other one. */
@ExpoModule(name = "Consumer")
object ConsumerModule : Module() {
    @JS
    fun forward(value: Shared): Shared = ProducerModule.bump(value)
}

private fun descriptorOf(owner: Class<*>, name: String): String {
    val method = owner.declaredMethods.firstOrNull { it.name == name } ?: return "<absent>"
    val parameters = method.parameterTypes.joinToString("") { descriptor(it) }
    return "($parameters)${descriptor(method.returnType)}"
}

private fun descriptor(type: Class<*>): String = when {
    type == Int::class.javaPrimitiveType -> "I"
    type == Void.TYPE -> "V"
    else -> "L" + type.name.replace('.', '/') + ";"
}

fun box(): String {
    // What a host does at startup: records and unions are looked up here when first needed.
    ExpoTypes.register(discoveredExpoTypes())

    assertExports(moduleDefinitionOf<ProducerModule>()) {
        function("bump") {
            args(buffered<Shared>())
            returns(buffered<Shared>())
            trampoline()
        }
        function("name") {
            args(buffered<String>())
            returns(slot<String>())
            trampoline()
        }
        property("count", slot<Int>()) { mutable() }
    }
    assertExports(moduleDefinitionOf<ConsumerModule>()) {
        function("forward") {
            args(buffered<Shared>())
            returns(buffered<Shared>())
            trampoline()
        }
    }

    val suffix = "__trampoline\$ExpoModulesV2"

    // The producer's definition is read back from its metadata, and is the producer's own object.
    val definition = moduleDefinitionOf<ProducerModule>()
    if (definition !== ProducerModule.`ModuleDefinition$ExpoModulesV2`) return "producer definition: $definition"
    if (definition.createModule() !is ProducerModule) return "producer creates the wrong module"

    val producer = mapOf(
        "bump$suffix" to "(I)I",
        // a String result takes a slot: AUTO prefers one on the way out
        "name$suffix" to "(I)Ljava/lang/String;",
        "getCount" to "()I",
        "setCount" to "(I)V",
    )
    for ((name, want) in producer) {
        val got = descriptorOf(ProducerModule::class.java, name)
        if (got != want) return "producer $name: expected $want, got $got"
    }

    // The consumer's own trampoline names a record it did not declare, and buffers it just the same.
    val got = descriptorOf(ConsumerModule::class.java, "forward$suffix")
    if (got != "(I)I") return "consumer forward: expected (I)I, got $got"

    // Calling across the boundary still works through the plain Kotlin methods.
    val bumped = ProducerModule.bump(Shared(1, "a"))
    if (bumped != Shared(2, "a")) return "bump gave $bumped"

    return "OK"
}
