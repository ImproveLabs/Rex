// RUN_PIPELINE_TILL: FRONTEND

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.SharedRef
import io.github.expo.modules.v2.Tag
import io.github.expo.modules.v2.Union
import io.github.expo.modules.v2.jsi.JavaScriptObject
import java.net.URI
import java.net.URL
import java.nio.file.Path
import java.util.UUID

<!UNION_ON_UNSUPPORTED_DECLARATION!>@Union
interface NotSealed<!>

@Union
<!UNION_ON_UNSUPPORTED_DECLARATION!>enum class NotAnEnum<!> { A }

@Union
<!UNION_ON_UNSUPPORTED_DECLARATION!>object NotAnObject<!>

<!UNION_WITH_TYPE_PARAMETERS!>@Union
sealed interface Generic<!><T> {
    <!UNION_UNSUPPORTED_VARIANT!>class Value<!><T>(val value: T) : Generic<T>
}

<!UNION_WITHOUT_VARIANTS!>@Union
sealed interface Empty<!>

// A whole number is an Int, any other number a Double.
@Union
sealed interface Numbers {
    @JvmInline
    value class Whole(val value: Int) : Numbers

    @JvmInline
    value class Fraction(val value: Double) : Numbers
}

// A Double takes every number, so an Int after it is never picked.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface FractionFirst<!> {
    @JvmInline
    value class Fraction(val value: Double) : FractionFirst

    @JvmInline
    value class Whole(val value: Int) : FractionFirst
}

// A Long takes every whole number an Int would.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface LongFirst<!> {
    @JvmInline
    value class Big(val value: Long) : LongFirst

    @JvmInline
    value class Small(val value: Int) : LongFirst
}

// A string URL refuses is a String.
@Union
sealed interface Link {
    @JvmInline
    value class Address(val url: URL) : Link

    @JvmInline
    value class Text(val text: String) : Link
}

// A String takes every string, so a URL after it is never picked.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface TextFirst<!> {
    @JvmInline
    value class Text(val text: String) : TextFirst

    @JvmInline
    value class Address(val url: URL) : TextFirst
}

// A string UUID refuses is a String.
@Union
sealed interface IdOrText {
    @JvmInline
    value class Id(val id: UUID) : IdOrText

    @JvmInline
    value class Text(val text: String) : IdOrText
}

// A String takes every string, so a UUID after it is never picked.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface TextBeforeId<!> {
    @JvmInline
    value class Text(val text: String) : TextBeforeId

    @JvmInline
    value class Id(val id: UUID) : TextBeforeId
}

// URI.create takes every string UUID does, so a UUID after a URI is never picked.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface UriBeforeId<!> {
    @JvmInline
    value class Location(val uri: URI) : UriBeforeId

    @JvmInline
    value class Id(val id: UUID) : UriBeforeId
}

// So does Paths.get.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface PathBeforeId<!> {
    @JvmInline
    value class Location(val path: Path) : PathBeforeId

    @JvmInline
    value class Id(val id: UUID) : PathBeforeId
}

// The other way round each is picked: a string UUID refuses can still be a URI.
@Union
sealed interface IdBeforeUri {
    @JvmInline
    value class Id(val id: UUID) : IdBeforeUri

    @JvmInline
    value class Location(val uri: URI) : IdBeforeUri
}

// The same inside a list: List<URI> takes every array List<UUID> would.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface UriListBeforeIdList<!> {
    @JvmInline
    value class Locations(val uris: List<URI>) : UriListBeforeIdList

    @JvmInline
    value class Ids(val ids: List<UUID>) : UriListBeforeIdList
}

// Neither a URL nor a UUID takes every string, so both are reachable in either order.
@Union
sealed interface AddressOrId {
    @JvmInline
    value class Address(val url: URL) : AddressOrId

    @JvmInline
    value class Id(val id: UUID) : AddressOrId
}

// Records told apart by the fields they need.
@Union
sealed interface Figures {
    @Record
    data class Circle(val x: Double, val y: Double, val radius: Double) : Figures

    @Record
    data class Point(val x: Double, val y: Double, val label: String? = null) : Figures
}

// An object with a Circle's fields has a Point's too.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface PointFirst<!> {
    @Record
    data class Point(val x: Double, val y: Double) : PointFirst

    @Record
    data class Circle(val x: Double, val y: Double, val radius: Double) : PointFirst
}

// A Map takes every object.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface MapFirst<!> {
    class Values(val values: Map<String, Int>) : MapFirst

    @Record
    data class Point(val x: Double, val y: Double) : MapFirst
}

// Two objects that cross as the same string.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface SameLiteral<!> {
    @Tag("auto")
    data object First : SameLiteral

    @Tag("auto")
    data object Second : SameLiteral
}

// A String takes "auto" too.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface LiteralAfterText<!> {
    @JvmInline
    value class Text(val text: String) : LiteralAfterText

    @Tag("auto")
    data object Auto : LiteralAfterText
}

open class Base : SharedObject()

class Derived : Base()

// A subclass first: a Base variant takes every Derived.
@Union
sealed interface SubclassFirst {
    class OfDerived(val value: Derived) : SubclassFirst

    class OfBase(val value: Base) : SubclassFirst
}

<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface SuperclassFirst<!> {
    class OfBase(val value: Base) : SuperclassFirst

    class OfDerived(val value: Derived) : SuperclassFirst
}

// Refs that carry different types: a ref the first refuses goes to the second.
@Union
sealed interface Refs {
    class OfText(val ref: SharedRef<StringBuilder>) : Refs

    class OfChars(val ref: SharedRef<CharSequence>) : Refs
}

// A ref of CharSequence takes every ref of StringBuilder.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface WideRefFirst<!> {
    class OfChars(val ref: SharedRef<CharSequence>) : WideRefFirst

    class OfText(val ref: SharedRef<StringBuilder>) : WideRefFirst
}

// Lists and maps told apart by what they hold.
@Union
sealed interface Collections {
    class Counts(val values: List<Int>) : Collections

    class Refs(val values: List<SharedRef<StringBuilder>>) : Collections

    class Words(val values: List<String>) : Collections

    class Totals(val totals: Map<String, Int>) : Collections

    class Names(val names: Map<String, String>) : Collections
}

// Inside a list a number is not checked against its type: a list of Int takes every list of numbers.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface CountsFirst<!> {
    class Counts(val values: List<Int>) : CountsFirst

    class Fractions(val values: List<Double>) : CountsFirst
}

// A Collection is a JavaScript array like a List, told apart by what it holds.
@Union
sealed interface Bags {
    class Counts(val values: Collection<Int>) : Bags

    class Words(val values: MutableCollection<String>) : Bags
}

// A Collection takes every array the List after it would.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface CollectionFirst<!> {
    class Any(val values: Collection<String>) : CollectionFirst

    class Ordered(val values: List<String>) : CollectionFirst
}

// A map of Any takes every map.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface AnyMapFirst<!> {
    class Anything(val values: Map<String, Any>) : AnyMapFirst

    class Names(val names: Map<String, String>) : AnyMapFirst
}

@Union
sealed interface Variants {
    <!UNION_UNSUPPORTED_VARIANT!>class TwoProperties<!>(val a: Int, val b: Int) : Variants

    <!UNION_UNSUPPORTED_VARIANT!>class NotAProperty<!>(a: Int) : Variants

    open <!UNION_UNSUPPORTED_VARIANT!>class Open<!>(val a: String) : Variants

    sealed <!UNION_UNSUPPORTED_VARIANT!>class Nested<!> : Variants

    <!UNION_UNSUPPORTED_VARIANT!>class Hidden<!>(private val a: Boolean) : Variants

    <!UNION_UNSUPPORTED_VARIANT!>class HoldsAUnion<!>(val numbers: Numbers) : Variants

    <!UNION_VARIANT_WITH_NULLABLE_VALUE!>class Nullable<!>(val a: List<Int>?) : Variants
}

enum class Priority(val value: Int) { LOW(0), HIGH(1) }

enum class Style { LIGHT, HEAVY }

// An Int-backed enum takes only its entries, so an Int after it still gets the rest.
@Union
sealed interface EnumThenInt {
    class Level(val priority: Priority) : EnumThenInt

    class Count(val count: Int) : EnumThenInt
}

// An Int takes every number an Int-backed enum would.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface IntThenEnum<!> {
    class Count(val count: Int) : IntThenEnum

    class Level(val priority: Priority) : IntThenEnum
}

// A String takes every name an enum would.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface TextThenEnum<!> {
    class Text(val text: String) : TextThenEnum

    class Named(val style: Style) : TextThenEnum
}

// Any takes every value, so a variant after it is never picked.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface AnyFirst<!> {
    class Anything(val value: Any) : AnyFirst

    @JvmInline
    value class Count(val value: Int) : AnyFirst
}

// JavaScriptObject takes every object, so a record after it is never picked.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface JsObjectFirst<!> {
    class Handle(val handle: JavaScriptObject) : JsObjectFirst

    @Record
    data class Point(val x: Double, val y: Double) : JsObjectFirst
}

// Declared last, the catch-alls get only what nothing before them takes.
@Union
sealed interface CatchAllsLast {
    @Record
    data class Point(val x: Double, val y: Double) : CatchAllsLast

    class Handle(val handle: JavaScriptObject) : CatchAllsLast

    class Anything(val value: Any) : CatchAllsLast
}

@Record
data class Sized(val width: Double)

@Record
data class Sized2D(val width: Double, val height: Double)

@Record
data class Labeled(val label: String)

// A case wrapping a record takes the objects that record takes: it needs the record's fields, not every
// object, so a case wrapping a record with other fields is still picked.
@Union
sealed interface WrappedRecords {
    class Fit(val sized: Sized) : WrappedRecords

    class Named(val labeled: Labeled) : WrappedRecords
}

// A case wrapping a record needing less takes every object of one needing more, as the record itself would.
<!UNION_UNREACHABLE_VARIANT!>@Union
sealed interface WrappedRecordsShadowed<!> {
    class Fit(val sized: Sized) : WrappedRecordsShadowed

    class Fit2D(val sized: Sized2D) : WrappedRecordsShadowed
}
