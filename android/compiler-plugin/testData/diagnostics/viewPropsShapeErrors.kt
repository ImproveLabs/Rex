// RUN_PIPELINE_TILL: FRONTEND

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.ViewProps

@ViewProps
<!VIEW_PROPS_ON_UNSUPPORTED_DECLARATION!>object NotAnObject<!>

@ViewProps
abstract <!VIEW_PROPS_ON_UNSUPPORTED_DECLARATION!>class NotAbstract<!>

@ViewProps
open <!VIEW_PROPS_ON_UNSUPPORTED_DECLARATION!>class NotOpen<!>

@ViewProps
@JvmInline
value <!VIEW_PROPS_ON_UNSUPPORTED_DECLARATION!>class NotAValueClass<!>(val a: Int = 0)

@ViewProps
@Record
<!VIEW_PROPS_ON_UNSUPPORTED_DECLARATION!>class NotARecord<!>(val a: Int)

@ViewProps
<!VIEW_PROPS_WITH_TYPE_PARAMETERS!>class Generic<!><T>

open class Base

@ViewProps
<!VIEW_PROPS_WITH_SUPERCLASS!>class Derived<!> : Base()

@ViewProps
<!VIEW_PROPS_WITHOUT_DEFAULTS_CONSTRUCTOR!>class NoDefaults<!>(val a: Int)

@ViewProps
class BadProps {
    var <!VIEW_PROP_UNSUPPORTED_SHAPE!>mutable<!>: Int = 0
    val <!VIEW_PROP_UNSUPPORTED_SHAPE!>delegated<!>: Int by lazy { 1 }
    val <!VIEW_PROP_UNSUPPORTED_SHAPE!>onPress<!>: () -> Unit = {}
}

/** An interface is fine, a computed property is not a prop, and the class may be a data class. */
@ViewProps
data class Fine(val title: String = "", val size: Double = 1.0) : Comparable<Fine> {
    val label: String get() = title

    override fun compareTo(other: Fine): Int = size.compareTo(other.size)
}
