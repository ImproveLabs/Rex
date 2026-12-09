package io.github.expo.modules.v2.testapp

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.Record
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
import io.github.expo.modules.v2.views.ViewPropsNatives
import io.github.expo.modules.v2.views.ViewPropsStage
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertSame

@Record
data class BoxShadow(
  val color: String,
  val radius: Double,
  val offset: Pair<Double, Double>,
  val inset: Boolean,
) : io.github.expo.modules.v2.records.Record

private val NO_SHADOW = BoxShadow("transparent", 0.0, 0.0 to 0.0, false)

private data class BoxProps(
  val title: String = "Box",
  val shadow: BoxShadow = NO_SHADOW,
  val outline: BoxShadow? = null,
  val width: Double = 0.0,
)

private const val BOX_TITLE = 0
private const val BOX_SHADOW = 1
private const val BOX_OUTLINE = 2
private const val BOX_WIDTH = 3

private val SHADOW_TYPE = TypeDescriptor.Simple(BoxShadow::class.java, false)
private val OUTLINE_TYPE = TypeDescriptor.Simple(BoxShadow::class.java, true)

private val BOX_SPECS = listOf(
  ViewPropSpec("title", AnyType(CommonDescriptors.STRING).buffered()),
  // A record in the bridge buffer, in the record codec's binary format.
  ViewPropSpec("shadow", AnyType(SHADOW_TYPE).buffered()),
  // A nullable record that doesn't use the buffer: it crosses as a JNI object.
  ViewPropSpec("outline", AnyType(OUTLINE_TYPE)),
  ViewPropSpec("width", AnyType(CommonDescriptors.DOUBLE_BOXED)),
)

private object BoxDecoder : ViewPropsDecoder<BoxProps>(BOX_SPECS) {
  private val defaults = BoxProps()

  override fun defaults() = defaults

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/views/ViewPropsCodec.h")
  private fun decode(baseHandle: Long, payloadLength: Int, releasedCount: Int, mode: Int): Long =
    stage(baseHandle, payloadLength, releasedCount, mode) { props, input ->
      BoxProps(
        title = input.bufferedString(BOX_TITLE, props.title, defaults.title),
        shadow = input.buffered(BOX_SHADOW, props.shadow, defaults.shadow, SHADOW_TYPE),
        outline = input.slot(BOX_OUTLINE, props.outline, defaults.outline, OUTLINE_TYPE),
        width = input.double(BOX_WIDTH, props.width, defaults.width),
      )
    }

  override fun changedMask(old: BoxProps, new: BoxProps, out: PropsMask) {
    if (old.title != new.title) out.set(BOX_TITLE)
    if (old.shadow != new.shadow) out.set(BOX_SHADOW)
    if (old.outline != new.outline) out.set(BOX_OUTLINE)
    if (old.width != new.width) out.set(BOX_WIDTH)
  }
}

/** View props whose values are records, buffered and as JNI objects. */
class ViewPropsRecordTest {
  companion object {
    init {
      ExpoHermes.ensureLoaded()
      registerDiscoveredTypes()
    }
  }

  private val runtime = HermesRuntime()
  private val codec = ViewPropsNatives.createCodec(BoxDecoder)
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

  private fun mount(handle: Long, mounted: MountedViewProps<BoxProps>?) = BoxDecoder.mount(handle, mounted)

  private val shadowJs = "{ color: 'red', radius: 4, offset: [1, 2], inset: true }"
  private val shadow = BoxShadow("red", 4.0, 1.0 to 2.0, true)

  @Test
  fun `a record crosses in the buffer and as a JNI object`() {
    val handle = commit("{ shadow: $shadowJs, outline: { color: 'blue', radius: 1, offset: [0, 0], inset: false } }")

    val props = mount(handle, null)!!.newProps
    assertEquals(shadow, props.shadow)
    assertEquals(BoxShadow("blue", 1.0, 0.0 to 0.0, false), props.outline)
  }

  @Test
  fun `a record sent again with the same fields is not a change`() {
    val first = commit("{ shadow: $shadowJs, width: 1 }")
    val mounted = mount(first, null)!!.new

    // A new JS object with equal fields: the commit changes nothing.
    assertEquals(0, commit("{ shadow: $shadowJs }", first))

    val second = commit("{ shadow: { color: 'red', radius: 5, offset: [1, 2], inset: true } }", first)
    val diff = mount(second, mounted)!!
    assertEquals(listOf("shadow"), diff.changedNames)
    assertEquals(5.0, diff.newProps.shadow.radius)
  }

  @Test
  fun `a record that doesn't convert fails alone`() {
    val first = commit("{ shadow: $shadowJs }")
    val mounted = mount(first, null)!!.new

    val second = commit("{ shadow: { color: 'red', radius: 'wide', offset: [1, 2], inset: true }, width: 9 }", first)
    val diff = mount(second, mounted)!!

    assertEquals(shadow, diff.newProps.shadow)
    assertEquals(9.0, diff.newProps.width)
    assertEquals(listOf("width"), diff.changedNames)
  }

  @Test
  fun `a record resets to its default`() {
    val first = commit("{ shadow: $shadowJs, outline: $shadowJs }")
    val mounted = mount(first, null)!!.new

    val diff = mount(commit("{ shadow: null, outline: undefined }", first), mounted)!!

    assertSame(NO_SHADOW, diff.newProps.shadow)
    assertNull(diff.newProps.outline)
  }

  @Test
  fun `records apply when the props don't fit the bridge buffer`() {
    // A 300,000-character title doesn't fit the 256 KiB bridge buffer: every value takes the slow mode.
    val handle = commit("{ title: 'x'.repeat(300000), shadow: $shadowJs, outline: $shadowJs, width: 3 }")

    val props = mount(handle, null)!!.newProps
    assertEquals(300_000, props.title.length)
    assertEquals(shadow, props.shadow)
    assertEquals(shadow, props.outline)
    assertEquals(3.0, props.width)
  }
}
