// FIR_IDENTICAL

package io.github.expo.modules.v2.testdata

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoView
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.moduleDefinitionOf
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
    val views = moduleDefinitionOf<CardsModule>().views()
    if (views.map { it.jsName } != listOf("CardView", "Fancy")) return "Fail: views are $views"

    val decoder = viewPropsDecoderFor<CardProps>()
    if (views.any { it.decoder !== decoder }) return "Fail: a view definition has another decoder"

    val card = views[0].createView("ctx")
    if (card !is CardView || card.context != "ctx") return "Fail: created $card"
    val fancy = views[1].createView("other")
    if (fancy !is FancyView || fancy.context != "other") return "Fail: created $fancy"
    if (FancyView.KIND != "fancy") return "Fail: the user's companion lost its members"

    // A view definition is an object: the same one every time, and the class's own.
    if (moduleDefinitionOf<CardsModule>().views()[0] !== views[0]) return "Fail: the view definition is made again"
    if (views[0] !== CardView.`ViewDefinition$ExpoModulesV2`) return "Fail: CardView's definition is not its nested object"

    if (moduleDefinitionOf<PlainModule>().views().isNotEmpty()) return "Fail: a module without views lists some"

    // The listed views first, then the nested ones in declaration order, each once.
    val nested = moduleDefinitionOf<NestedModule>().views().map { it.jsName }
    if (nested != listOf("CardView", "Second", "Inner")) return "Fail: NestedModule views are $nested"
    val inner = moduleDefinitionOf<NestedModule>().views()[2].createView("ctx")
    if (inner !is NestedModule.InnerView || inner.context != "ctx") return "Fail: created $inner"

    val solo = moduleDefinitionOf<OnlyNestedModule>().views().map { it.jsName }
    if (solo != listOf("Solo")) return "Fail: OnlyNestedModule views are $solo"

    return "OK"
}
