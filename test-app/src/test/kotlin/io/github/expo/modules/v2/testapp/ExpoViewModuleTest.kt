package io.github.expo.modules.v2.testapp

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoView
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.moduleDefinitionOf
import io.github.expo.modules.v2.testsupport.ExpoHermes
import io.github.expo.modules.v2.testsupport.HermesRuntime
import io.github.expo.modules.v2.views.NativeView
import io.github.expo.modules.v2.views.viewPropsDecoderFor
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertSame
import kotlin.test.assertTrue

@ViewProps
class TileProps {
  val label: String = ""
  val size: Double = 1.0
}

@ViewProps
class BadgeViewProps {
  val count: Int = 0
}

/** A desktop stand-in for a platform view: its context is whatever the host passes. */
@ExpoView
class TileView(val context: Any) : NativeView<TileProps>

@ExpoView(name = "Badge")
class BadgeView(val context: Any) : NativeView<BadgeViewProps>

@ExpoModule(name = "Tiles", views = [TileView::class, BadgeView::class])
class TilesModule : Module() {
  @JS
  fun answer(): Int = 42
}

/** A view declared inside its module, which the module doesn't list. */
@ExpoModule(name = "Chips")
class ChipsModule : Module() {
  @ExpoView
  class ChipView(val context: Any) : NativeView<TileProps>
}

/** Counts its instances, so a test can tell whether listing its views created one. */
@ExpoModule(name = "CountedTiles", views = [TileView::class])
class CountedTilesModule : Module() {
  init {
    created++
  }

  companion object {
    var created = 0
  }
}

/** The views of a module, as the host registers them and as JavaScript reads them from the module. */
class ExpoViewModuleTest {
  companion object {
    init {
      ExpoHermes.ensureLoaded()
    }

    /** What `expo-modules-core` installs; this one records its calls and returns a tagged object. */
    private const val FACTORY = """
      globalThis.factoryCalls = [];
      globalThis.expo.__createNativeViewComponent = (name, displayName, validAttributes, directEventTypes) => {
        factoryCalls.push({ name, displayName, validAttributes, directEventTypes });
        return { component: name };
      };
    """
  }

  private val runtime = HermesRuntime()

  @AfterTest
  fun tearDown() = runtime.close()

  private fun eval(source: String) = runtime.evaluate(source)

  @Test
  fun `the views come from the definition, so listing them never creates the module`() {
    CountedTilesModule.created = 0
    val definition = moduleDefinitionOf<CountedTilesModule>()
    assertEquals(listOf("TileView"), definition.views().map { it.jsName })
    assertEquals(0, CountedTilesModule.created, "the definition lists its views without a module")

    runtime.moduleRegistry.register(definition)
    assertEquals(1, CountedTilesModule.created, "registering creates the module once")

    val views = runtime.moduleRegistry.views()
    assertEquals(listOf("ViewManagerAdapter_CountedTiles", "ViewManagerAdapter_CountedTiles_TileView"), views.map { it.componentName })
    assertSame(TileView.`ViewDefinition$ExpoModulesV2`, views.single { !it.isDefault }.definition)
    assertEquals(1, CountedTilesModule.created, "listing the views does not create it again")
  }

  @Test
  fun `the registry lists each view under its component name, and the first one as the default view too`() {
    runtime.moduleRegistry.register(moduleDefinitionOf<TilesModule>())

    val views = runtime.moduleRegistry.views()

    assertEquals(
      listOf("ViewManagerAdapter_Tiles", "ViewManagerAdapter_Tiles_TileView", "ViewManagerAdapter_Tiles_Badge"),
      views.map { it.componentName },
    )
    assertEquals(listOf(true, false, false), views.map { it.isDefault })
    assertSame(viewPropsDecoderFor<TileProps>(), views[1].definition.decoder)
    val view = views[1].definition.createView("context")
    assertTrue(view is TileView && view.context == "context")
  }

  @Test
  fun `JavaScript reads a view from its module as the component the factory creates`() {
    runtime.moduleRegistry.register(moduleDefinitionOf<TilesModule>())
    eval(FACTORY)

    assertEquals("ViewManagerAdapter_Tiles_TileView", eval("expo.modules.Tiles.TileView.component").getString())
    assertEquals(
      """{"name":"ViewManagerAdapter_Tiles_TileView","displayName":"TileView",""" +
        """"validAttributes":{"label":true,"size":true},"directEventTypes":{}}""",
      eval("JSON.stringify(factoryCalls[0])").getString(),
    )
    // The module's other exports are still there.
    assertEquals(42, eval("expo.modules.Tiles.answer()").getInt())
  }

  @Test
  fun `the component is created once and replaces the getter`() {
    runtime.moduleRegistry.register(moduleDefinitionOf<TilesModule>())
    eval(FACTORY)

    assertTrue(eval("expo.modules.Tiles.Badge === expo.modules.Tiles.Badge").getBool())
    assertEquals(1, eval("factoryCalls.length").getInt())
    assertTrue(eval("'value' in Object.getOwnPropertyDescriptor(expo.modules.Tiles, 'Badge')").getBool())
  }

  @Test
  fun `the default view is not enumerated, the named views are`() {
    runtime.moduleRegistry.register(moduleDefinitionOf<TilesModule>())
    eval(FACTORY)

    assertEquals("""["answer","TileView","Badge"]""", eval("JSON.stringify(Object.keys(expo.modules.Tiles))").getString())
    assertEquals(
      "ViewManagerAdapter_Tiles",
      eval("expo.modules.Tiles.__expo_default_view__.component").getString(),
    )
    assertEquals("TileView", eval("factoryCalls[0].displayName").getString())
  }

  @Test
  fun `a view declared inside its module is one of its views without being listed`() {
    runtime.moduleRegistry.register(moduleDefinitionOf<ChipsModule>())
    eval(FACTORY)

    assertEquals(
      listOf("ViewManagerAdapter_Chips", "ViewManagerAdapter_Chips_ChipView"),
      runtime.moduleRegistry.views().map { it.componentName },
    )
    assertEquals("ViewManagerAdapter_Chips_ChipView", eval("expo.modules.Chips.ChipView.component").getString())
  }

  @Test
  fun `reading a view without the factory throws`() {
    runtime.moduleRegistry.register(moduleDefinitionOf<TilesModule>())

    val message = eval(
      "(() => { try { expo.modules.Tiles.TileView; return 'no error'; } catch (e) { return e.message; } })()",
    ).getString()

    assertTrue("expo.__createNativeViewComponent" in message, message)
  }
}
