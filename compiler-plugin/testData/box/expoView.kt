// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoView
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.views.NativeView
import io.github.expo.modules.v2.views.viewPropsDecoderFor

@ViewProps
class CardProps {
    val title: String = "Untitled"
    val radius: Double = 4.0
}

/** A desktop stand-in for a platform view: its context is a `String`. */
@ExpoView
class CardView(val context: String) : NativeView<CardProps> {
    /** Another constructor, which the view type doesn't use. */
    constructor(context: String, extra: Int) : this("$context$extra")
}

/** The props come through a base class's type parameter, as they do through `ExpoNativeView<P>`. */
abstract class BaseView<P : Any>(val context: String) : NativeView<P>

@ExpoView(name = "Fancy")
class FancyView(context: String) : BaseView<CardProps>(context) {
    companion object {
        const val KIND = "fancy"
    }
}

@ExpoModule(name = "Cards", views = [CardView::class, FancyView::class])
class CardsModule : Module()

@ExpoModule(name = "Plain")
class PlainModule : Module()

/** Nested views need no listing. A nested view listed too comes once, where it is listed. */
@ExpoModule(name = "Nested", views = [CardView::class, NestedModule.Second::class])
class NestedModule : Module() {
    @ExpoView(name = "Inner")
    class InnerView(val context: String) : NativeView<CardProps>

    @ExpoView
    class Second(val context: String) : NativeView<CardProps>

    /** Not a view: nested classes without @ExpoView are left alone. */
    class Helper
}

@ExpoModule(name = "OnlyNested")
class OnlyNestedModule : Module() {
    @ExpoView
    class Solo(val context: String) : NativeView<CardProps>
}

fun box(): String {
    val views = CardsModule().`views$ExpoModulesV2`()
    if (views.map { it.jsName } != listOf("CardView", "Fancy")) return "Fail: views are $views"

    val decoder = viewPropsDecoderFor<CardProps>()
    if (views.any { it.decoder !== decoder }) return "Fail: a view type has another decoder"

    val card = views[0].createView("ctx")
    if (card !is CardView || card.context != "ctx") return "Fail: created $card"
    val fancy = views[1].createView("other")
    if (fancy !is FancyView || fancy.context != "other") return "Fail: created $fancy"
    if (FancyView.KIND != "fancy") return "Fail: the user's companion lost its members"

    // The view type is made once, with its class.
    if (CardsModule().`views$ExpoModulesV2`()[0] !== views[0]) return "Fail: the view type is made again"

    if (PlainModule().`views$ExpoModulesV2`().isNotEmpty()) return "Fail: a module without views lists some"

    // The listed views first, then the nested ones in declaration order, each once.
    val nested = NestedModule().`views$ExpoModulesV2`().map { it.jsName }
    if (nested != listOf("CardView", "Second", "Inner")) return "Fail: NestedModule views are $nested"
    val inner = NestedModule().`views$ExpoModulesV2`()[2].createView("ctx")
    if (inner !is NestedModule.InnerView || inner.context != "ctx") return "Fail: created $inner"

    val solo = OnlyNestedModule().`views$ExpoModulesV2`().map { it.jsName }
    if (solo != listOf("Solo")) return "Fail: OnlyNestedModule views are $solo"

    return "OK"
}
