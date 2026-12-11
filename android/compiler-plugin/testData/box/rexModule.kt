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

@Record
data class RexPoint(val x: Double, val y: Double)

/**
 * Rex: `@RexModule` is read as `@ExpoModule` and `@Rex` as `@JS`, so JavaScript sees exactly what
 * it would see under Expo's own annotations - the same definition, slots, buffers and trampolines -
 * and `@JS` keeps working beside `@Rex`. What Rust may call is told apart at run time.
 */
@RexModule(name = "Rexed")
class RexedModule : Module() {
    @Event
    val onMoved = event<RexPoint>()

    @Rex
    fun add(a: Int, b: Int): Int = a + b

    @Rex
    fun greet(name: String): String = "Hello, $name"

    @Rex(name = "middle")
    fun centroid(points: List<RexPoint>): RexPoint = points.first()

    @Rex
    suspend fun later(x: Int): Int = x

    @Rex
    var counter: Int = 0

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
            method("centroid__trampoline\$ExpoModulesV2")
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
