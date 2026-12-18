// RUN_PIPELINE_TILL: FRONTEND
// RENDER_DIAGNOSTICS_MESSAGES

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Module
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcSpec

// A closure fun interface (REXC.md 5.5) crosses as its method's lambda type, suspend or not; one of primitives boxes
// nothing. A generic one, one with a receiver, one over 8 parameters and one that takes or returns a function type are
// refused with the fix named.
fun interface Tick { fun tick(frame: Long, dt: Float, live: Boolean): Double }
fun interface Done { fun run() }
fun interface Named { fun name(id: Int): String }
fun interface Maybe { fun of(value: Int?): Int }
fun interface Generic<T> { fun of(value: T): Int }
fun interface Later { suspend fun of(value: Int): Int }
fun interface Nested { fun of(f: (Int) -> Int): Int }
fun interface Wide { fun of(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int, i: Int): Int }

@RexcSpec(name = "RexcPrimitiveFunInterfaces")
abstract class RexcPrimitiveFunInterfaces : Module() {
    @Rexc
    fun onTick(tick: Tick, done: Done): Double = tick.tick(1L, 0.5f, true).also { done.run() }

    @Rexc
    fun named(f: Named) = f.name(1)

    @Rexc
    fun maybe(f: Maybe) = f.of(null)

    @Rexc
    fun <!JS_UNSUPPORTED_FUNCTION_SHAPE("take a generic fun interface - a closure names its types")!>generic<!>(f: Generic<Int>) = f.of(1)

    @Rexc
    suspend fun later(f: Later) = f.of(1)

    @Rexc
    fun <!JS_UNSUPPORTED_FUNCTION_SHAPE("take a fun interface that takes or returns a function type")!>nested<!>(f: Nested) = f.of { it }

    @Rexc
    fun <!JS_UNSUPPORTED_FUNCTION_SHAPE("take a fun interface whose method has more than 8 parameters - pass a @Record that holds them instead")!>wide<!>(f: Wide) = f.of(1, 2, 3, 4, 5, 6, 7, 8, 9)
}
