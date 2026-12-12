// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.boxsupport.assertExports
import io.github.expo.modules.v2.boxsupport.buffered
import io.github.expo.modules.v2.boxsupport.slot
import io.github.expo.modules.v2.jsi.JavaScriptValue
import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec

@Record
data class RexPoint(val x: Double, val y: Double)

/**
 * Rex: a generated Spec declares the module; its `@Rex` members are exported as `@JS` ones would be, so
 * JavaScript sees exactly what it would see under Expo's own annotations - the same definition, slots,
 * buffers and trampolines - bound to the overrides of the implementing class, which takes its name from
 * the Spec. Its own `@JS` members keep working beside them.
 */
@RexSpec(name = "Rexed")
abstract class RexedSpec : Module() {
    @Event @RexPin(fingerprint = "0000000000000001")
    val onMoved = event<RexPoint>()

    @Rex @RexPin(fingerprint = "0000000000000002", shape = "(II)I")
    abstract fun add(a: Int, b: Int): Int

    @Rex @RexPin(fingerprint = "0000000000000003", shape = "(b)S")
    abstract fun greet(name: String): String

    @Rex @RexPin(fingerprint = "0000000000000004", shape = "(b)b")
    abstract fun middle(points: List<RexPoint>): RexPoint

    @Rex @RexPin(fingerprint = "0000000000000005", shape = "a(I)b")
    abstract suspend fun later(x: Int): Int

    @Rex @get:RexPin(fingerprint = "0000000000000006", shape = "()I") @set:RexPin(fingerprint = "0000000000000007", shape = "(I)V")
    abstract var counter: Int
}

@RexModule
class RexedModule : RexedSpec() {
    override fun add(a: Int, b: Int): Int = a + b

    override fun greet(name: String): String = "Hello, $name"

    override fun middle(points: List<RexPoint>): RexPoint = points.first()

    override suspend fun later(x: Int): Int = x

    override var counter: Int = 0

    @JS
    fun kindOf(value: JavaScriptValue): String = value.toString()
}

fun box(): String {
    val module = RexedModule()
    val name = module.`define$ExpoModulesV2`(io.github.expo.modules.v2.modules.ModuleBuilder())
    if (name != "Rexed") return "FAIL: name $name"
    assertExports(module) {
        function("add") {
            args(slot<Int>(), slot<Int>())
            returns(slot<Int>())
        }
        function("greet") {
            args(buffered<String>())
            returns(slot<String>())
            trampoline()
        }
        function("middle") {
            args(buffered<List<RexPoint>>())
            returns(buffered<RexPoint>())
            trampoline()
        }
        function("later") {
            args(slot<Int>())
            returns(slot<Int>())
            trampoline()
            async()
        }
        function("kindOf") {
            args(slot<JavaScriptValue>())
            returns(slot<String>())
        }
        property("counter", slot<Int>()) { mutable() }
        event("moved", buffered<RexPoint>())
    }
    return "OK"
}
