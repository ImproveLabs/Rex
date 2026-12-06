// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.views.PropsMask
import io.github.expo.modules.v2.views.viewPropsDecoderFor
import java.lang.reflect.Modifier
import kotlin.time.Duration

@Record
data class Shadow(val radius: Double, val color: String)

enum class Tint { LIGHT, DARK }

/**
 * Every prop shape the decoder reads differently: unboxed and nullable scalars (raw), strings,
 * enums, records and lists (buffered), and a type that crosses as a scalar but is converted from it.
 */
@ViewProps
class CardProps(val title: String = "Untitled") {
    val radius: Double = 4.0
    val visible: Boolean = true
    val count: Int = 0
    val opacity: Float? = null
    val subtitle: String? = null
    val tint: Tint = Tint.LIGHT
    val shadow: Shadow? = null
    val tags: List<String> = emptyList()
    val delay: Duration = Duration.ZERO

    /** Computed, so not a prop. */
    val label: String get() = "$title!"
}

/** A user-declared companion gets the decoder property next to its own members. */
@ViewProps
data class WithCompanion(val size: Int = 1) {
    companion object {
        const val UNIT = "dp"
    }
}

fun box(): String {
    val decoder = viewPropsDecoderFor<CardProps>()

    val names = decoder.props.map { it.name }
    val expectedNames = listOf(
        "title", "radius", "visible", "count", "opacity", "subtitle", "tint", "shadow", "tags", "delay",
    )
    if (names != expectedNames) return "Fail: props are $names"

    // Scalars cross raw, nullable or not; strings, enums, records and lists ride the buffer.
    val buffered = decoder.props.filter { it.type.useBuffer }.map { it.name }
    val expectedBuffered = listOf("title", "subtitle", "tint", "shadow", "tags")
    if (buffered != expectedBuffered) return "Fail: buffered props are $buffered"

    val nullable = decoder.props.filter { it.type.isNullable }.map { it.name }
    if (nullable != listOf("opacity", "subtitle", "shadow")) return "Fail: nullable props are $nullable"

    val defaults = decoder.defaults()
    if (defaults.title != "Untitled" || defaults.radius != 4.0 || defaults.tint != Tint.LIGHT) {
        return "Fail: defaults are ${defaults.title}, ${defaults.radius}, ${defaults.tint}"
    }
    if (decoder.defaults() !== defaults) return "Fail: the defaults are made again on each call"
    if (defaults !is Cloneable) return "Fail: CardProps did not get the Cloneable supertype"

    // Only the generated code sets the props, on a clone, so their fields are not final.
    val finalFields = CardProps::class.java.declaredFields
        .filter { !Modifier.isStatic(it.modifiers) && Modifier.isFinal(it.modifiers) }
        .map { it.name }
    if (finalFields.isNotEmpty()) return "Fail: final prop fields $finalFields"

    val same = PropsMask(decoder.size)
    decoder.changedMask(defaults, CardProps(), same)
    if (!same.isEmpty) return "Fail: equal props differ in $same"

    val changed = PropsMask(decoder.size)
    decoder.changedMask(defaults, CardProps(title = "Other"), changed)
    if (changed.toString() != "[0]") return "Fail: changed props are $changed"

    val other = viewPropsDecoderFor<WithCompanion>()
    if (other.props.map { it.name } != listOf("size")) return "Fail: WithCompanion props are ${other.props}"
    if (other.defaults() != WithCompanion()) return "Fail: WithCompanion defaults are ${other.defaults()}"
    if (WithCompanion.UNIT != "dp") return "Fail: the user's companion lost its members"

    return "OK"
}
