// RUN_PIPELINE_TILL: FRONTEND

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.Union
import dev.improve.rex.Rex
import dev.improve.rex.RexSpec
import dev.improve.rex.RexUnion
import dev.improve.rex.RustOnly

// Accepted: cases JavaScript could not tell apart, and a nullable single value. Rust names the case.
@RexUnion
sealed interface Moved {
    @Record
    data class Opened(val id: Int) : Moved

    @Record
    data class Launched(val id: Int) : Moved

    @JvmInline
    value class Placed(val at: Double?) : Moved

    data object Gone : Moved
}

// The same under @Union: JavaScript's rules apply.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface Shown<!> {
    @Record
    data class Opened(val id: Int) : Shown

    @Record
    data class Launched(val id: Int) : Shown
}

@Record
data class Wrapped(val moved: Moved)

@Union
sealed interface Picked {
    @JvmInline
    value class Index(val value: Int) : Picked

    data object Unpicked : Picked
}

// Accepted: a case holding another union, an @Union or a @RexUnion. Rust names both cases.
@RexUnion
sealed interface Answer {
    @JvmInline
    value class Chosen(val value: Picked) : Answer

    @JvmInline
    value class Again(val value: Moved) : Answer

    data object Skipped : Answer
}

// The same under @Union: JavaScript can't pick a case inside a case, and the message names @RexUnion.
@Union
sealed interface Asked {
    @JvmInline
    value <!UNION_UNSUPPORTED_VARIANT!>class Chosen<!>(val value: Picked) : Asked

    data object Skipped : Asked
}

@RexSpec(name = "RexUnionChecked")
abstract class RexUnionChecked : Module() {
    // Rust-only: accepted.
    @Rex
    @RustOnly
    fun apply(moved: Moved): Moved = moved

    @Rex
    @RustOnly
    fun listen(handler: (List<Moved>) -> Unit) = Unit

    @Event
    @RustOnly
    val onMoved = event<Moved>()

    // Exposed to JavaScript: each names the union.
    @Rex
    fun <!REX_UNION_IN_JAVASCRIPT!>exposed<!>(moved: Moved) = Unit

    @Rex
    fun <!REX_UNION_IN_JAVASCRIPT!>inRecord<!>(): Wrapped = Wrapped(Moved.Gone)

    @Rex
    fun <!REX_UNION_IN_JAVASCRIPT!>inLambda<!>(handler: (Moved) -> Unit) = Unit

    @Rex
    var <!REX_UNION_IN_JAVASCRIPT!>last<!>: Moved? = null

    @Event
    val <!REX_UNION_IN_JAVASCRIPT!>onShown<!> = event<Map<String, Moved>>()

    @JS
    fun <!REX_UNION_IN_JAVASCRIPT!>scripted<!>(moved: Moved) = Unit

    // @RustOnly belongs on a @Rex member or an @Event.
    @JS
    @RustOnly
    fun <!REX_RUST_ONLY_MISPLACED!>jsOnly<!>() = Unit
}

@ExpoModule
class NotRex : Module() {
    @Event
    @RustOnly
    val <!REX_RUST_ONLY_MISPLACED!>onNothing<!> = event<Int>()
}
