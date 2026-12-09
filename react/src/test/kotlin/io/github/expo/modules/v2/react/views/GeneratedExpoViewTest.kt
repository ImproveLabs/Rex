@file:Suppress("DEPRECATION")

package io.github.expo.modules.v2.react.views

import android.content.Context
import com.facebook.react.bridge.BridgeReactContext
import com.facebook.react.bridge.CatalystInstance
import com.facebook.react.bridge.JavaOnlyMap
import com.facebook.react.fabric.mounting.SurfaceMountingManager
import com.facebook.react.internal.featureflags.ReactNativeFeatureFlagsForTests
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.UIManagerModule
import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoView
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.moduleDefinitionOf
import io.github.expo.modules.v2.views.ModuleView
import io.github.expo.modules.v2.views.PropsDiff
import io.github.expo.modules.v2.views.ViewPropsStage
import io.github.expo.modules.v2.views.viewPropsDecoderFor
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.kotlin.mock
import org.mockito.kotlin.whenever
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import kotlin.test.assertEquals
import kotlin.test.assertSame
import kotlin.test.assertTrue

@ViewProps
data class TagProps(val title: String = "Untitled", val radius: Double = 4.0)

@ExpoView
class TagView(context: Context) : ExpoNativeView<TagProps>(context) {
  val diffs = mutableListOf<PropsDiff<TagProps>>()

  override fun didUpdateProps(diff: PropsDiff<TagProps>) {
    diffs += diff
  }
}

@ExpoModule(name = "Tags", views = [TagView::class])
class TagsModule : Module()

/**
 * A view the compiler plugin generated everything for: its props decoder, its view type and the
 * module's list of views, mounted by React Native's own mounting layer through [ExpoViewManager].
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class GeneratedExpoViewTest {
  private val surfaceId = 1
  private val tag = 7
  private val key = ExpoViewManager.PROPS_HANDLE_KEY

  private lateinit var themedContext: ThemedReactContext
  private lateinit var definition: ExpoViewDefinition<*, *>
  private lateinit var surface: SurfaceMountingManager

  @Before
  fun setUp() {
    ReactNativeFeatureFlagsForTests.setUp()
    val reactContext = BridgeReactContext(RuntimeEnvironment.getApplication()).apply {
      initializeWithInstance(mockCatalystInstance())
    }
    themedContext = ThemedReactContext(reactContext, reactContext, null, surfaceId)

    val view = moduleDefinitionOf<TagsModule>().views().single()
    definition = ExpoViewDefinition.of(ModuleView("Tags", view, isDefault = false))
    surface = MountingHarness.startSurface(ExpoViewManager(definition), themedContext, surfaceId)
  }

  private fun view() = surface.getView(tag) as TagView

  @Test
  fun `the definition has the component name and the generated decoder`() {
    assertEquals("ViewManagerAdapter_Tags_TagView", definition.name)
    assertSame(viewPropsDecoderFor<TagProps>(), definition.decoder)
  }

  @Test
  fun `the generated view type creates the view with React Native's context`() {
    val handle = ViewPropsStage.put(TagProps(title = "Tag")).toDouble()

    surface.preallocateView(definition.name, tag, JavaOnlyMap.of("opacity", 0.5, key, handle), null, true)

    assertSame(themedContext, view().context)
    val diff = view().diffs.single()
    assertTrue(diff.isInitial)
    assertEquals(TagProps(title = "Tag"), view().props)
    assertEquals(0.5f, view().alpha)
  }

  @Test
  fun `the generated changedMask finds what changed for a view that skipped a commit`() {
    val first = ViewPropsStage.put(TagProps(title = "Tag")).toDouble()
    surface.preallocateView(definition.name, tag, JavaOnlyMap.of(key, first), null, true)

    // Staged without a base, as a commit whose changes are unknown: the mount compares the props.
    val latest = ViewPropsStage.put(TagProps(title = "Tag", radius = 8.0)).toDouble()
    surface.updateProps(tag, JavaOnlyMap.of(key, latest))

    assertEquals(listOf("radius"), view().diffs.last().changedNames)
  }

  private fun mockCatalystInstance(): CatalystInstance {
    val queues = MountingHarness.mainThreadQueues()
    return mock<CatalystInstance>().also {
      whenever(it.reactQueueConfiguration).thenReturn(queues)
      whenever(it.getNativeModule(UIManagerModule::class.java)).thenReturn(mock<UIManagerModule>())
      whenever(it.isDestroyed).thenReturn(false)
    }
  }
}
