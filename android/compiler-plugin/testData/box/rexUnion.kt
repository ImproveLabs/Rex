// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.boxsupport.rustOnlyExports
import io.github.expo.modules.v2.types.TypeDescriptor
import io.github.expo.modules.v2.types.anyConverter
import io.github.expo.modules.v2.unions.UnionValue
import dev.improve.rex.Rex
import dev.improve.rex.RexModule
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

/** Members and events that use one are `@RustOnly`: declared for Rust, left out of JavaScript's registry. */
@RexModule
class Changes : Module() {
    @Event
    @RustOnly
    val onChange = event<Change>()

    @Rex
    @RustOnly
    fun apply(change: Change): Change = change

    @Rex
    @RustOnly
    fun each(handler: (Change) -> Unit) = handler(Change.Closed)

    @Rex
    fun count(): Int = 0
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

    val rustOnly = rustOnlyExports(Changes())
    if (rustOnly != setOf("change", "apply", "each")) return "Fail: Rust-only exports are $rustOnly"
    return "OK"
}
