// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.Union
import io.github.expo.modules.v2.boxsupport.rustOnlyExports
import io.github.expo.modules.v2.types.TypeDescriptor
import io.github.expo.modules.v2.types.anyConverter
import io.github.expo.modules.v2.unions.UnionValue
import dev.improve.rex.Rex
import dev.improve.rex.RexModule
import dev.improve.rex.RexPin
import dev.improve.rex.RexSpec
import dev.improve.rex.RexUnion
import dev.improve.rex.RustOnly

/**
 * Rex: a `@RexUnion` crosses by case index, so it may have cases JavaScript could not tell apart (two
 * records with the same fields, two cases carrying an Int) and a case whose single value is nullable.
 */
@RexUnion
sealed interface Change {
    @Record
    data class Opened(val id: Int, val title: String) : Change

    @Record
    data class Launched(val id: Int, val title: String) : Change

    @JvmInline
    value class Placed(val at: Double?) : Change

    @JvmInline
    value class Count(val value: Int) : Change

    @JvmInline
    value class Total(val value: Int) : Change

    data object Closed : Change
}

/** A JavaScript union, which a `@RexUnion`'s case may hold. */
@Union
sealed interface Consent {
    @JvmInline
    value class Later(val value: Int) : Consent

    @Record
    data class Denied(val reason: String) : Consent

    data object Granted : Consent
}

/** Rex: a `@RexUnion` case may hold another union, as may a record inside one. */
@RexUnion
sealed interface Reply {
    @JvmInline
    value class Answered(val value: Consent) : Reply

    @JvmInline
    value class Nested(val value: Change) : Reply

    @Record
    data class Asked(val question: String, val consent: Consent, val previous: Consent?) : Reply
}

/** Members and events that use one are `@RustOnly`: declared for Rust, left out of JavaScript's registry. */
@RexSpec(name = "Changes")
abstract class ChangesSpec : Module() {
    @Event @RustOnly @RexPin(fingerprint = "0000000000000001")
    val onChange = event<Change>()

    @Rex @RustOnly @RexPin(fingerprint = "0000000000000002", shape = "(b)b")
    abstract fun apply(change: Change): Change

    @Rex @RustOnly @RexPin(fingerprint = "0000000000000003", shape = "(f)V")
    abstract fun each(handler: (Change) -> Unit)

    @Rex @RexPin(fingerprint = "0000000000000004", shape = "()I")
    abstract fun count(): Int
}

@RexModule
class Changes : ChangesSpec() {
    override fun apply(change: Change): Change = change

    override fun each(handler: (Change) -> Unit) = handler(Change.Closed)

    override fun count(): Int = 0
}

private val change = TypeDescriptor.Simple(Change::class.java, false).anyConverter

private fun crosses(value: Change, index: Int, payload: Any?): String? {
    val crossed = change.toJni(value) as UnionValue
    if (crossed.index != index || crossed.payload != payload) return "$value crossed as ${crossed.index}/${crossed.payload}"
    val back = change.fromJni(UnionValue(index, payload))
    if (back != value) return "#$index/$payload came back as $back"
    return null
}

fun box(): String {
    crosses(Change.Opened(1, "a"), 0, mapOf("id" to 1, "title" to "a"))?.let { return "Fail: $it" }
    crosses(Change.Launched(1, "a"), 1, mapOf("id" to 1, "title" to "a"))?.let { return "Fail: $it" }
    crosses(Change.Placed(0.5), 2, 0.5)?.let { return "Fail: $it" }
    crosses(Change.Placed(null), 2, null)?.let { return "Fail: $it" }
    crosses(Change.Count(3), 3, 3)?.let { return "Fail: $it" }
    crosses(Change.Total(3), 4, 3)?.let { return "Fail: $it" }
    crosses(Change.Closed, 5, null)?.let { return "Fail: $it" }

    // A union inside a union crosses as the outer case's index and the inner union's own value.
    val reply = TypeDescriptor.Simple(Reply::class.java, false).anyConverter
    for (value in listOf(
        Reply.Answered(Consent.Later(2)),
        Reply.Answered(Consent.Denied("no")),
        Reply.Answered(Consent.Granted),
        Reply.Nested(Change.Count(4)),
        Reply.Nested(Change.Closed),
        Reply.Asked("q", Consent.Granted, Consent.Later(1)),
        Reply.Asked("r", Consent.Denied("x"), null),
    )) {
        val crossed = reply.toJni(value)
        val back = reply.fromJni(crossed)
        if (back != value) return "Fail: $value crossed as $crossed and came back as $back"
    }
    val nested = reply.toJni(Reply.Nested(Change.Count(4))) as UnionValue
    val inner = nested.payload as? UnionValue
    if (nested.index != 1 || inner?.index != 3 || inner.payload != 4) return "Fail: Nested crossed as ${nested.index}/${nested.payload}"

    val rustOnly = rustOnlyExports(Changes())
    if (rustOnly != setOf("change", "apply", "each")) return "Fail: Rust-only exports are $rustOnly"
    return "OK"
}
