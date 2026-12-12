// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Event
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.Tag
import io.github.expo.modules.v2.Union
import io.github.expo.modules.v2.types.TypeDescriptor
import io.github.expo.modules.v2.types.anyConverter
import io.github.expo.modules.v2.unions.UnionValue
import dev.improve.rex.Rex
import dev.improve.rex.RexModule

/**
 * Rex: a union whose cases hold the union itself more than once (JSON's shapes: a list of values and
 * a map of them), and a record with two fields of its own type. Each member's canonical signature
 * names the type inside itself by name; the compilation would not end if a nested reference took the
 * outer one off the path, so the next case or field walked the whole type again.
 */
@Union
sealed interface Json {
    @Tag("null")
    data object Null : Json

    @JvmInline
    value class Number(val value: Double) : Json

    @JvmInline
    value class Items(val items: List<Json>) : Json

    @JvmInline
    value class Fields(val entries: Map<String, Json>) : Json
}

@Record
data class Node(val label: String, val left: Node?, val right: Node?, val children: List<Node>)

@RexModule
class Trees : Module() {
    @Event
    val onChanged = event<Json>()

    @Rex
    fun echo(value: Json): Json = value

    @Rex
    fun depth(node: Node): Int =
        1 + maxOf(node.left?.let(::depth) ?: 0, node.right?.let(::depth) ?: 0, node.children.maxOfOrNull(::depth) ?: 0)
}

private val json = TypeDescriptor.Simple(Json::class.java, false).anyConverter

fun box(): String {
    val value = Json.Fields(mapOf("a" to Json.Items(listOf(Json.Number(1.0), Json.Null))))
    val crossed = json.toJni(value) as UnionValue
    if (crossed.index != 3) return "Fail: Fields crossed as case ${crossed.index}"
    val back = json.fromJni(crossed)
    if (back != value) return "Fail: $value came back as $back"
    val tree = Node("root", Node("left", null, null, emptyList()), null, listOf(Node("child", null, Node("deep", null, null, emptyList()), emptyList())))
    if (Trees().depth(tree) != 3) return "Fail: depth"
    return "OK"
}
