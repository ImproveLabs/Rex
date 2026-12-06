// RUN_PIPELINE_TILL: FRONTEND

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoView
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.views.NativeView

@ViewProps
class CardProps(val title: String = "")

class NotProps(val title: String = "")

@ExpoView
abstract <!EXPO_VIEW_ON_UNSUPPORTED_DECLARATION!>class NotAbstract<!>(context: String) : NativeView<CardProps>

@ExpoView
<!EXPO_VIEW_ON_UNSUPPORTED_DECLARATION!>object NotAnObject<!> : NativeView<CardProps>

@ExpoView
<!EXPO_VIEW_NOT_A_NATIVE_VIEW!>class NotANativeView<!>(context: String)

@ExpoView
<!EXPO_VIEW_PROPS_NOT_VIEW_PROPS!>class WrongProps<!>(context: String) : NativeView<NotProps>

@ExpoView
<!EXPO_VIEW_WITHOUT_CONTEXT_CONSTRUCTOR!>class NoContext<!>() : NativeView<CardProps>

@ExpoView
<!EXPO_VIEW_WITHOUT_CONTEXT_CONSTRUCTOR!>class TwoContexts<!>(context: String) : NativeView<CardProps> {
    constructor(context: Int) : this(context.toString())
}

@ExpoView
class Fine(context: String) : NativeView<CardProps>

@ExpoView(name = "Fine")
class AlsoFine(context: String) : NativeView<CardProps>

@ExpoModule(name = "NotAView", views = [NotProps::class])
<!EXPO_MODULE_VIEW_NOT_EXPO_VIEW!>class NotAViewModule<!> : Module()

@ExpoModule(name = "Duplicates", views = [Fine::class, AlsoFine::class])
<!EXPO_MODULE_DUPLICATE_VIEW_NAME!>class DuplicatesModule<!> : Module()

/** A nested view counts as one of the module's views, so its name clashes with a listed one. */
@ExpoModule(name = "Mixed", views = [Fine::class])
<!EXPO_MODULE_DUPLICATE_VIEW_NAME!>class MixedModule<!> : Module() {
    @ExpoView(name = "Fine")
    class Inner(context: String) : NativeView<CardProps>
}
