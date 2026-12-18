// RUN_PIPELINE_TILL: FRONTEND
// RENDER_DIAGNOSTICS_MESSAGES

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Module
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcSpec

// Kotlin's unsigned integers do not cross to Rust, as a parameter, a result, a property or inside a list, map or
// lambda: each is refused with the signed type that holds it. Rust-declared types carry u8, u16 and u32 as Int and Long.
@RexcSpec(name = "RexcUnsigned")
abstract class RexcUnsigned : Module() {
    @Rexc
    fun signed(small: Int, large: Long): Long = large

    @Rexc
    fun <!REXC_UNSIGNED_INTEGER("UInt; a Long, which holds every UInt")!>takes<!>(value: UInt): Int = 0

    @Rexc
    fun <!REXC_UNSIGNED_INTEGER("ULong; a Long, or a String for values past Long.MAX_VALUE")!>gives<!>(): ULong = 0u

    @Rexc
    fun <!REXC_UNSIGNED_INTEGER("UShort; an Int, which holds every UShort")!>listed<!>(values: List<UShort>): Int = 0

    @Rexc
    fun <!REXC_UNSIGNED_INTEGER("UByte; an Int, which holds every UByte")!>mapped<!>(values: Map<String, UByte?>): Int = 0

    @Rexc
    fun <!REXC_UNSIGNED_INTEGER("UInt; a Long, which holds every UInt")!>handler<!>(f: (Int) -> UInt) {}

    @Rexc
    val <!REXC_UNSIGNED_INTEGER("UInt; a Long, which holds every UInt")!>count<!>: UInt = 0u
}
