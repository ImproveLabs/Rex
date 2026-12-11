// FIR_IDENTICAL
// A package's generated type index names this file's private classes. The JVM allows it - Kotlin
// compiles them package-private, and the index sits in their package - but Kotlin's IR validator
// checks Kotlin's visibility rules, which no generated declaration in another file can meet.
// DISABLE_IR_VISIBILITY_CHECKS: JVM_IR

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoSharedObject
import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.Union
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.boxsupport.assertExports
import io.github.expo.modules.v2.boxsupport.isRegistered
import io.github.expo.modules.v2.boxsupport.slot
import io.github.expo.modules.v2.discoveredExpoTypes
import io.github.expo.modules.v2.moduleDefinitionOf
import io.github.expo.modules.v2.records.codecFor
import io.github.expo.modules.v2.views.viewPropsDecoderFor

/**
 * `discoveredExpoTypes()` is an index by class name, not a list: registering it registers no
 * class, and a registry looks a class up in it the first time something needs that class. One index
 * covers shared objects, records, unions and view props, private ones included.
 */
@Record
private data class Point(val x: Int = 0) : io.github.expo.modules.v2.records.Record

/** View props are indexed too: their decoder, private or not. */
@ViewProps
class CardProps {
    val title: String = ""
}

@ViewProps
private class SecretProps {
    val count: Int = 0
}

@Union
sealed interface Shape {
    @Record
    data class Circle(val radius: Double) : Shape

    @Record
    data class Square(val side: Int, val label: String) : Shape
}

@ExpoSharedObject
class Song : SharedObject() {
    @JS
    fun next(): Song? = null
}

@ExpoSharedObject
class Unused : SharedObject()

class Outer {
    /** Private and nested: the package's index still reaches it, the JVM seeing a package-private class. */
    @Record
    private data class Hidden(val y: Int = 0) : io.github.expo.modules.v2.records.Record

    companion object {
        fun hiddenCodec(): Any = codecFor<Hidden>()
    }
}

object Holder {
    /** A nested class: looked up by its binary name, `...Holder$Inner`. */
    @ExpoSharedObject
    class Inner : SharedObject()
}

@ExpoModule
class Songs : Module() {
    @JS
    fun first(): Song? = null
}

/** Called at the top level: the index's lookup belongs to a property initializer here. */
val topLevelIndex = discoveredExpoTypes()

fun box(): String {
    val index = discoveredExpoTypes()

    // Records and unions are in the same index, their codecs handed back by class name.
    if (index.recordCodecOf(Point::class.java.name) !== codecFor<Point>()) return "Point's codec"
    if (index.unionCodecOf(Shape::class.java.name)?.unionClass != Shape::class.java) return "Shape's codec"
    if (index.recordCodecOf(Song::class.java.name) != null) return "a shared object is not a record"
    if (index.sharedObjectDefinitionOf(Point::class.java.name) != null) return "a record is not a shared object"
    val hidden = index.recordCodecOf("io.github.expo.modules.v2.testdata.Outer\$Hidden")
    if (hidden == null || hidden !== Outer.hiddenCodec()) return "Outer.Hidden's codec: $hidden"
    if (index.viewPropsDecoderOf(CardProps::class.java.name) !== viewPropsDecoderFor<CardProps>()) return "CardProps' decoder"
    if (index.viewPropsDecoderOf(SecretProps::class.java.name) !== viewPropsDecoderFor<SecretProps>()) return "SecretProps' decoder"
    if (index.viewPropsDecoderOf(Point::class.java.name) != null) return "a record is not a view props class"

    // `codecFor<T>()` is the generated codec itself, with no registry involved.
    if (codecFor<Point>().schema.fields.map { it.name } != listOf("x")) return "Point's fields"

    // Lookups by `Class.getName`; anything else is unknown.
    if (index.sharedObjectDefinitionOf(Song::class.java.name) !== Song.`SharedObjectDefinition$ExpoModulesV2`) return "Song"
    if (index.sharedObjectDefinitionOf(Holder.Inner::class.java.name) !== Holder.Inner.`SharedObjectDefinition$ExpoModulesV2`) {
        return "Inner is not under ${Holder.Inner::class.java.name}"
    }
    if (index.sharedObjectDefinitionOf("io.github.expo.modules.v2.testdata.Holder.Inner") != null) return "a dotted nested name matched"
    if (index.sharedObjectDefinitionOf(Songs::class.java.name) != null) return "a module is not a shared object class"
    if (topLevelIndex.sharedObjectDefinitionOf(Song::class.java.name) !== Song.`SharedObjectDefinition$ExpoModulesV2`) return "top-level index"

    // Registering the index registers nothing yet.
    ExpoTypes.register(index)
    if (isRegistered(Song::class) || isRegistered(Unused::class)) return "registering the index registered a class"

    // Describing the module needs Song's id: Song is looked up now, and only Song.
    assertExports(moduleDefinitionOf<Songs>()) {
        function("first") { returns(slot<Song?>()) }
    }
    if (!isRegistered(Song::class)) return "Song was not looked up"
    if (isRegistered(Unused::class)) return "Unused was registered"

    // Nothing registers itself any more: the class has no static field that would on loading.
    val leftovers = Song::class.java.declaredFields.map { it.name }.filter { it.endsWith("\$ExpoModulesV2") }
    if (leftovers.isNotEmpty()) return "Song still declares $leftovers"

    return "OK"
}
