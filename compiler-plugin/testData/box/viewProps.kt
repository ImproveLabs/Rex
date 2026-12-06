// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.views.PropsMask
import io.github.expo.modules.v2.views.ViewPropsStage
import io.github.expo.modules.v2.views.viewPropsDecoderFor
import java.lang.reflect.Modifier
import kotlin.reflect.KProperty1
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

/**
 * `diff.changed(CardProps::title)` becomes `diff.changed(0)`. A reference held in a variable is not
 * rewritten, and the call finds the prop by name.
 */
fun diffByProperty(): String {
    val decoder = viewPropsDecoderFor<CardProps>()
    val mounted = decoder.mount(ViewPropsStage.put(CardProps()), null)?.new ?: return "Fail: nothing mounted"
    val diff = decoder.mount(ViewPropsStage.put(CardProps(title = "Other")), mounted)
        ?: return "Fail: no diff for a changed title"

    if (!diff.changed(CardProps::title)) return "Fail: title did not change"
    if (diff.changed(CardProps::radius)) return "Fail: radius changed"
    if (diff.changed(CardProps::delay)) return "Fail: delay changed"

    val held: KProperty1<CardProps, *> = CardProps::title
    if (!diff.changed(held)) return "Fail: title did not change by a held reference"

    return "OK"
}

/**
 * `diff.changed { title }` becomes `diff.changed(0)`. Any other lambda is called on the old and the
 * new props, and the results are compared.
 */
fun diffByLambda(): String {
    val decoder = viewPropsDecoderFor<CardProps>()
    val initial = decoder.mount(ViewPropsStage.put(CardProps()), null) ?: return "Fail: nothing mounted"
    if (!initial.changed { radius }) return "Fail: radius not changed on the first update"
    if (!initial.changed { title.length }) return "Fail: a derived value not changed on the first update"

    // As long as "Untitled", so a lambda that reads the length sees no change.
    val diff = decoder.mount(ViewPropsStage.put(CardProps(title = "Renamed!")), initial.new)
        ?: return "Fail: no diff for a changed title"

    if (!diff.changed { title }) return "Fail: title did not change"
    if (diff.changed { radius }) return "Fail: radius changed"
    if (diff.changed { delay }) return "Fail: delay changed"
    if (diff.changed { shadow }) return "Fail: shadow changed"

    // Not rewritten: a derived value, a computed property and a held lambda are compared by value.
    if (diff.changed { title.length }) return "Fail: the title length changed"
    if (!diff.changed { label }) return "Fail: label did not change"
    val held: CardProps.() -> Any? = { title }
    if (!diff.changed(held)) return "Fail: title did not change by a held lambda"

    return "OK"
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

    diffByProperty().let { if (it != "OK") return it }
    diffByLambda().let { if (it != "OK") return it }

    return "OK"
}
