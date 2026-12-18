// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.boxsupport.argumentDescriptors
import io.github.expo.modules.v2.converters.SlotFunction
import io.github.expo.modules.v2.types.TypeDescriptor
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcModule
import dev.improve.rexc.RexcPin
import dev.improve.rexc.RexcSpec

fun interface Tick { fun tick(frame: Long, dt: Float, live: Boolean, scale: Double, id: Int): Double }
fun interface Done { fun run() }

/**
 * A fun interface whose method takes and returns only primitives is a function parameter whose descriptor carries a
 * factory: it wraps a SlotFunction (what Rust's closure is on the JVM) in the interface, so a call passes 64-bit slots
 * and boxes nothing. Its shape and canonical text are those of the lambda type of the method.
 */
@RexcSpec(name = "Ticks")
abstract class TicksSpec : Module() {
    @Rexc @RexcPin(fingerprint = "0000000000000001", shape = "(ff)D")
    abstract fun onTick(tick: Tick, done: Done): Double
}

@RexcModule
class TicksModule : TicksSpec() {
    override fun onTick(tick: Tick, done: Done): Double = tick.tick(1L, 0.5f, true, 2.0, 7).also { done.run() }
}

fun box(): String {
    val args = argumentDescriptors(TicksModule(), "onTick")
    val tick = args[0] as? TypeDescriptor.Function ?: return "FAIL: tick is ${args[0]}"
    val done = args[1] as? TypeDescriptor.Function ?: return "FAIL: done is ${args[1]}"
    val tickShape = tick.primitive?.shape ?: return "FAIL: tick has no primitive factory"
    if (tickShape != "JFZDI>D") return "FAIL: tick shape $tickShape"
    if (done.primitive?.shape != ">V") return "FAIL: done shape ${done.primitive?.shape}"
    if (tick.params.size != 5) return "FAIL: tick params ${tick.params}"

    val seen = mutableListOf<List<Long>>()
    val slots = object : SlotFunction {
        override fun callSlots(a0: Long, a1: Long, a2: Long, a3: Long, a4: Long, a5: Long, a6: Long, a7: Long): Long {
            seen += listOf(a0, a1, a2, a3, a4, a5, a6, a7)
            return java.lang.Double.doubleToRawLongBits(4.25)
        }
    }
    val made = tick.primitive!!.factory(slots) as Tick
    val result = made.tick(-3L, -0.0f, true, 1.5, Int.MIN_VALUE)
    if (result != 4.25) return "FAIL: result $result"
    val expected = listOf(
        -3L,
        java.lang.Float.floatToRawIntBits(-0.0f).toLong() and 0xFFFFFFFFL,
        1L,
        java.lang.Double.doubleToRawLongBits(1.5),
        Int.MIN_VALUE.toLong(),
        0L, 0L, 0L,
    )
    if (seen.single() != expected) return "FAIL: slots ${seen.single()} != $expected"
    (done.primitive!!.factory(slots) as Done).run()
    if (seen.size != 2 || seen[1] != List(8) { 0L }) return "FAIL: done slots ${seen.getOrNull(1)}"
    return "OK"
}
