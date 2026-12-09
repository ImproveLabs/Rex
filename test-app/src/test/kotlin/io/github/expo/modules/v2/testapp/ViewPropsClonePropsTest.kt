package io.github.expo.modules.v2.testapp

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.testsupport.ExpoHermes
import io.github.expo.modules.v2.testsupport.HermesRuntime
import io.github.expo.modules.v2.types.AnyType
import io.github.expo.modules.v2.types.CommonDescriptors
import io.github.expo.modules.v2.types.TypeDescriptor
import io.github.expo.modules.v2.types.buffered
import io.github.expo.modules.v2.views.MountedViewProps
import io.github.expo.modules.v2.views.PropsMask
import io.github.expo.modules.v2.views.ViewPropSpec
import io.github.expo.modules.v2.views.ViewPropsDecoder
import io.github.expo.modules.v2.views.ViewPropsInput
import io.github.expo.modules.v2.views.ViewPropsNatives
import io.github.expo.modules.v2.views.ViewPropsStage
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotSame
import kotlin.test.assertSame

private const val PANEL_TITLE = 0
private const val PANEL_WIDTH = 1
private const val PANEL_VISIBLE = 2
private const val PANEL_SHADOW = 3
private const val PANEL_TAGS = 4

// The descriptors, hoisted as a `@ViewProps` class hoists them into its `type$N` fields.
private val PANEL_SHADOW_TYPE = TypeDescriptor.Simple(BoxShadow::class.java, false)
private val PANEL_TAGS_TYPE = TypeDescriptor.Parametrized(List::class.java, false, arrayOf(CommonDescriptors.STRING))

/**
 * Clone-based props, written by hand in the shape a `@ViewProps` class would generate: typed fields
 * that only the generated code sets, a shallow clone per commit, then only the touched fields.
 */
private class PanelProps private constructor() : Cloneable {
  var title: String = "Panel"
    private set
  var width: Double = 100.0
    private set
  var visible: Boolean = true
    private set
  var shadow: BoxShadow = BoxShadow("none", 0.0, 0.0 to 0.0, false)
    private set
  var tags: List<String> = emptyList()
    private set

  public override fun clone(): PanelProps = super.clone() as PanelProps

  fun applyTouched(input: ViewPropsInput): PanelProps {
    val next = clone()
    var i = input.nextTouched(0)
    while (i >= 0) {
      when (i) {
        PANEL_TITLE -> next.title = input.bufferedString(i, title, DEFAULTS.title)
        PANEL_WIDTH -> next.width = input.double(i, width, DEFAULTS.width)
        PANEL_VISIBLE -> next.visible = input.boolean(i, visible, DEFAULTS.visible)
        PANEL_SHADOW -> next.shadow = input.buffered(i, shadow, DEFAULTS.shadow, PANEL_SHADOW_TYPE)
        PANEL_TAGS -> next.tags = input.buffered(i, tags, DEFAULTS.tags, PANEL_TAGS_TYPE)
      }
      i = input.nextTouched(i + 1)
    }
    return next
  }

  companion object {
    val DEFAULTS = PanelProps()
  }
}

private object PanelDecoder : ViewPropsDecoder<PanelProps>(
  listOf(
    ViewPropSpec("title", AnyType(CommonDescriptors.STRING).buffered()),
    ViewPropSpec("width", AnyType(CommonDescriptors.DOUBLE_BOXED)),
    ViewPropSpec("visible", AnyType(CommonDescriptors.BOOLEAN_BOXED)),
    ViewPropSpec("shadow", AnyType(PANEL_SHADOW_TYPE).buffered()),
    ViewPropSpec("tags", AnyType(PANEL_TAGS_TYPE).buffered()),
  ),
) {
  override fun defaults() = PanelProps.DEFAULTS

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/views/ViewPropsCodec.h")
  private fun decode(baseHandle: Long, payloadLength: Int, releasedCount: Int, mode: Int): Long =
    stage(baseHandle, payloadLength, releasedCount, mode) { props, input -> props.applyTouched(input) }

  override fun changedMask(old: PanelProps, new: PanelProps, out: PropsMask) {
    if (old.title != new.title) out.set(PANEL_TITLE)
    if (old.width != new.width) out.set(PANEL_WIDTH)
    if (old.visible != new.visible) out.set(PANEL_VISIBLE)
    if (old.shadow != new.shadow) out.set(PANEL_SHADOW)
    if (old.tags !== new.tags) out.set(PANEL_TAGS)
  }
}

/** Clone-based props: typed fields, built from the previous props and the touched props only. */
class ViewPropsClonePropsTest {
  companion object {
    init {
      ExpoHermes.ensureLoaded()
      registerDiscoveredTypes()
    }
  }

  private val runtime = HermesRuntime()
  private val codec = ViewPropsNatives.createCodec(PanelDecoder)
  private val handles = mutableListOf<Long>()

  @AfterTest
  fun tearDown() {
    handles.forEach(ViewPropsStage::release)
    ViewPropsNatives.destroyCodec(codec)
    runtime.close()
  }

  private fun commit(source: String, previous: Long = 0): Long =
    ViewPropsNatives.stageForTesting(codec, runtime.evaluate("($source)"), previous).also {
      if (it != 0L) handles += it
    }

  private fun mount(handle: Long, mounted: MountedViewProps<PanelProps>?) = PanelDecoder.mount(handle, mounted)

  @Test
  fun `a commit copies the props it is built on and sets only the touched fields`() {
    val first = commit("{ title: 'One', tags: ['a'], shadow: { color: 'red', radius: 2, offset: [0, 1], inset: false } }")
    val mounted = mount(first, null)!!.new
    val second = commit("{ width: 50, visible: false }", first)

    val diff = mount(second, mounted)!!

    val props = diff.newProps
    assertEquals("One", props.title)
    assertEquals(50.0, props.width)
    assertEquals(false, props.visible)
    assertEquals(BoxShadow("red", 2.0, 0.0 to 1.0, false), props.shadow)
    assertEquals(listOf("width", "visible"), diff.changedNames)
    // The props before are untouched, and untouched objects are shared, not copied.
    assertNotSame(mounted.props, props)
    assertEquals(100.0, mounted.props.width)
    assertEquals(true, mounted.props.visible)
    assertSame(mounted.props.tags, props.tags)
    assertSame(mounted.props.shadow, props.shadow)
  }

  @Test
  fun `resets restore the defaults and the defaults are never modified`() {
    val first = commit("{ title: 'One', width: 5 }")
    val mounted = mount(first, null)!!.new

    val diff = mount(commit("{ title: null, width: undefined }", first), mounted)!!

    assertEquals("Panel", diff.newProps.title)
    assertEquals(100.0, diff.newProps.width)
    assertEquals("Panel", PanelProps.DEFAULTS.title)
    assertEquals(100.0, PanelProps.DEFAULTS.width)
  }

  @Test
  fun `a mount that skipped a commit compares the fields`() {
    val a = commit("{ width: 1 }")
    val mounted = mount(a, null)!!.new
    val b = commit("{ width: 2, title: 'B' }", a)
    val c = commit("{ width: 1 }", b)

    assertEquals(listOf("title"), mount(c, mounted)!!.changedNames)
  }
}
