// RUN_PIPELINE_TILL: FRONTEND
// RENDER_DIAGNOSTICS_MESSAGES

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Module
import dev.improve.rex.Rex
import dev.improve.rex.RexSpec

// A member takes at most eight arguments (Expo's Trampoline.MAX_ARGUMENTS), and so does a closure parameter: Rust
// calls both. Past that, the message says to pass a record.
@RexSpec(name = "RexArity")
abstract class RexArity : Module() {
    @Rex
    fun eight(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int): Int = a + b + c + d + e + f + g + h

    @Rex
    fun <!JS_UNSUPPORTED_FUNCTION_SHAPE("declare more than 8 arguments (this one declares 9) - pass a @Record that holds them instead")!>nine<!>(
        a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int, i: Int,
    ): Int = a + b + c + d + e + f + g + h + i

    @Rex
    fun eightClosure(f: (Int, Int, Int, Int, Int, Int, Int, Int) -> Unit) = f(1, 2, 3, 4, 5, 6, 7, 8)

    @Rex
    fun <!JS_UNSUPPORTED_FUNCTION_SHAPE("take a function type with more than 8 parameters - pass a @Record that holds them instead")!>nineClosure<!>(
        f: (Int, Int, Int, Int, Int, Int, Int, Int, Int) -> Unit,
    ) = f(1, 2, 3, 4, 5, 6, 7, 8, 9)

    @Rex
    suspend fun <!JS_UNSUPPORTED_FUNCTION_SHAPE("take a function type with more than 8 parameters - pass a @Record that holds them instead")!>nineSuspendClosure<!>(
        f: suspend (Int, Int, Int, Int, Int, Int, Int, Int, Int) -> Unit,
    ) = f(1, 2, 3, 4, 5, 6, 7, 8, 9)
}
