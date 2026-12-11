// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Buffer
import io.github.expo.modules.v2.BufferMode
import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.boxsupport.assertExports
import io.github.expo.modules.v2.boxsupport.buffered
import io.github.expo.modules.v2.boxsupport.slot
import io.github.expo.modules.v2.discoveredExpoTypes
import io.github.expo.modules.v2.jsi.JavaScriptValue
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.moduleDefinitionOf

@Record
data class Point(val x: Double, val y: Double)

@Record(bufferSafe = false)
data class Holder(val value: Any?)

/**
 * Every value shape the emitter has to describe, so the transport decision for each is pinned in one
 * place. The rule under test: buffer whenever the wire format allows it, except a primitive array.
 */
@ExpoModule
object Values : Module() {
    // Nullable scalars box, so they ride the buffer; their non-null forms cannot.
    @JS
    fun nullableScalars(a: Int?, b: Long?, c: Float?, d: Double?, e: Boolean?): Int? = a

    @JS
    fun unboxedScalars(a: Int, b: Long, c: Float, d: Double, e: Boolean): Int = a

    // Primitive arrays are already a bulk region copy, so they stay in their slot.
    @JS
    fun arrays(a: IntArray, b: DoubleArray?, c: ByteArray): Int = a.size

    // Containers buffer when nothing inside needs a JNI round trip.
    @JS
    fun containers(
        list: List<String>,
        map: Map<String, Int>,
        set: Set<String>,
        array: Array<String>,
    ): Int = list.size + map.size + set.size + array.size

    // Nullability lives on the element, not the container.
    @JS
    fun nullableElements(values: List<String?>, nullableList: List<Int>?): Int = values.size

    // A record buffers when it declares itself buffer-safe.
    @JS
    fun echoPoint(point: Point): Point = point

    // ...and rides its Map bridge when it does not.
    @JS
    fun echoHolder(holder: Holder): Holder = holder

    // A container of records inherits the record's safety.
    @JS
    fun points(values: List<Point>): Int = values.size

    @JS
    fun holders(values: List<Holder>): Int = values.size

    // By default, Any and the JSI handles keep their slot.
    @JS
    fun dynamic(value: Any?, handle: JavaScriptValue): Int = handle.hashCode()

    // Buffer.YES moves Any onto the payload, alone or inside a container, and the Any result too.
    // The handle has no binary encoding, so it keeps its slot.
    @JS
    @BufferMode(Buffer.YES)
    fun dynamicOptedIn(
        value: Any?,
        list: List<Any?>,
        map: Map<String, Any>,
        handle: JavaScriptValue,
    ): Any? = value

    // `returns` alone moves only the Any result onto the payload.
    @JS
    @BufferMode(returns = Buffer.YES)
    fun dynamicResult(value: Any?): List<Any?> = listOf(value)

    // A record rides its own transport, so Buffer.YES does not override an unsafe schema.
    @JS
    fun holderOptedIn(@BufferMode(Buffer.YES) holder: Holder): Int = 0

    // Buffer.NO on a value the default would have buffered.
    @JS
    fun optedOut(@BufferMode(Buffer.NO) values: List<String>): Int = values.size

    // Buffer.YES on the one shape the default declines.
    @JS
    @BufferMode(Buffer.YES)
    fun optedIn(values: IntArray): Int = values.size
}

private fun descriptorOf(name: String): String {
    val method = Values::class.java.declaredMethods.firstOrNull { it.name == name }
        ?: return "<absent>"
    val parameters = method.parameterTypes.joinToString("") { descriptor(it) }
    return "($parameters)${descriptor(method.returnType)}"
}

private fun descriptor(type: Class<*>): String = when {
    type == Int::class.javaPrimitiveType -> "I"
    type == Long::class.javaPrimitiveType -> "J"
    type == Float::class.javaPrimitiveType -> "F"
    type == Double::class.javaPrimitiveType -> "D"
    type == Boolean::class.javaPrimitiveType -> "Z"
    type == Void.TYPE -> "V"
    type.isArray -> "[" + descriptor(type.componentType)
    else -> "L" + type.name.replace('.', '/') + ";"
}

fun box(): String {
    // What a host does at startup: records and unions are looked up here when first needed.
    ExpoTypes.register(discoveredExpoTypes())

    assertExports(moduleDefinitionOf<Values>()) {
        function("nullableScalars") {
            args(buffered<Int?>(), buffered<Long?>(), buffered<Float?>(), buffered<Double?>(), buffered<Boolean?>())
            returns(buffered<Int?>())
            trampoline()
        }
        function("unboxedScalars") {
            args(slot<Int>(), slot<Long>(), slot<Float>(), slot<Double>(), slot<Boolean>())
            returns(slot<Int>())
        }
        function("arrays") {
            args(slot<IntArray>(), slot<DoubleArray?>(), slot<ByteArray>())
            returns(slot<Int>())
        }
        function("containers") {
            args(buffered<List<String>>(), buffered<Map<String, Int>>(), buffered<Set<String>>(), buffered<Array<String>>())
            returns(slot<Int>())
            trampoline()
        }
        function("nullableElements") {
            args(buffered<List<String?>>(), buffered<List<Int>?>())
            returns(slot<Int>())
            trampoline()
        }
        function("echoPoint") {
            args(buffered<Point>())
            returns(buffered<Point>())
            trampoline()
        }
        function("echoHolder") {
            args(slot<Holder>())
            returns(slot<Holder>())
            trampoline()
        }
        function("points") {
            args(buffered<List<Point>>())
            returns(slot<Int>())
            trampoline()
        }
        function("holders") {
            args(slot<List<Holder>>())
            returns(slot<Int>())
            trampoline()
        }
        function("dynamic") {
            args(slot<Any?>(), slot<JavaScriptValue>())
            returns(slot<Int>())
        }
        function("dynamicOptedIn") {
            args(buffered<Any?>(), buffered<List<Any?>>(), buffered<Map<String, Any>>(), slot<JavaScriptValue>())
            returns(buffered<Any?>())
            trampoline()
        }
        function("dynamicResult") {
            args(slot<Any?>())
            returns(buffered<List<Any?>>())
            trampoline()
        }
        function("holderOptedIn") {
            args(slot<Holder>())
            returns(slot<Int>())
            trampoline()
        }
        function("optedOut") {
            args(slot<List<String>>())
            returns(slot<Int>())
        }
        function("optedIn") {
            args(buffered<IntArray>())
            returns(slot<Int>())
            trampoline()
        }
    }

    val suffix = "__trampoline\$ExpoModulesV2"
    val expected = mapOf(
        // all five arguments buffered, plus a buffered Int? result
        "nullableScalars$suffix" to "(I)I",
        // nothing to convert and nothing bufferable: no trampoline at all
        "unboxedScalars$suffix" to "<absent>",
        // arrays keep their slots, so again no trampoline
        "arrays$suffix" to "<absent>",
        // four buffered containers and an unboxed Int result
        "containers$suffix" to "(I)I",
        "nullableElements$suffix" to "(I)I",
        // a buffer-safe record rides the payload both ways
        "echoPoint$suffix" to "(I)I",
        // an unsafe record crosses as a JMap in a slot, both ways
        "echoHolder$suffix" to "(Ljava/util/Map;)Ljava/util/Map;",
        "points$suffix" to "(I)I",
        // a list of unsafe records is a JList slot
        "holders$suffix" to "(Ljava/util/List;)I",
        // Any and a handle both stay in slots, and neither needs conversion
        "dynamic$suffix" to "<absent>",
        // three buffered Any arguments, the handle in its slot, and the buffered Any result
        "dynamicOptedIn$suffix" to "(Lio/github/expo/modules/v2/jsi/JavaScriptValue;I)I",
        // the Any argument in its slot, and the buffered result
        "dynamicResult$suffix" to "(Ljava/lang/Object;)I",
        // the unsafe record still crosses as a JMap in a slot
        "holderOptedIn$suffix" to "(Ljava/util/Map;)I",
        // Buffer.NO puts the list back in a slot, but it still needs no conversion
        "optedOut$suffix" to "<absent>",
        // Buffer.YES moves the primitive array onto the payload
        "optedIn$suffix" to "(I)I",
    )
    for ((name, want) in expected) {
        val got = descriptorOf(name)
        if (got != want) return "$name: expected $want, got $got"
    }
    return "OK"
}
