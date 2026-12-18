// RUN_PIPELINE_TILL: FRONTEND

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.Union
import dev.improve.rexc.Rexc
import dev.improve.rexc.RexcSpec
import dev.improve.rexc.RexcUnion
import dev.improve.rexc.RS

// Accepted: cases JavaScript could not tell apart, and a nullable single value. Rust names the case.
@RexcUnion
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

// Accepted: a case holding another union, an @Union or a @RexcUnion. Rust names both cases.
@RexcUnion
sealed interface Answer {
    @JvmInline
    value class Chosen(val value: Picked) : Answer

    @JvmInline
    value class Again(val value: Moved) : Answer

    data object Skipped : Answer
}

// The same under @Union: JavaScript can't pick a case inside a case, and the message names @RexcUnion.
@Union
sealed interface Asked {
    @JvmInline
    value <!UNION_UNSUPPORTED_VARIANT!>class Chosen<!>(val value: Picked) : Asked

    data object Skipped : Asked
}

@RexcSpec(name = "RexcUnionChecked")
abstract class RexcUnionChecked : Module() {
    // Rust-only: accepted.
    @Rexc
    @RS
    fun apply(moved: Moved): Moved = moved

    @Rexc
    @RS
    fun listen(handler: (List<Moved>) -> Unit) = Unit

    @Event
    @RS
    val onMoved = event<Moved>()

    // Exposed to JavaScript: each names the union.
    @Rexc
    fun <!REXC_UNION_IN_JAVASCRIPT!>exposed<!>(moved: Moved) = Unit

    @Rexc
    fun <!REXC_UNION_IN_JAVASCRIPT!>inRecord<!>(): Wrapped = Wrapped(Moved.Gone)

    @Rexc
    fun <!REXC_UNION_IN_JAVASCRIPT!>inLambda<!>(handler: (Moved) -> Unit) = Unit

    @Rexc
    var <!REXC_UNION_IN_JAVASCRIPT!>last<!>: Moved? = null

    @Event
    val <!REXC_UNION_IN_JAVASCRIPT!>onShown<!> = event<Map<String, Moved>>()

    @JS
    fun <!REXC_UNION_IN_JAVASCRIPT!>scripted<!>(moved: Moved) = Unit

    // @RS belongs on a @Rexc member or an @Event.
    @JS
    @RS
    fun <!REXC_RS_MISPLACED!>jsOnly<!>() = Unit
}

@ExpoModule
class NotRexc : Module() {
    @Event
    @RS
    val <!REXC_RS_MISPLACED!>onNothing<!> = event<Int>()
}
