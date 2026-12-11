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
import io.github.expo.modules.v2.views.ViewPropsNatives
import io.github.expo.modules.v2.views.ViewPropsStage
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

private const val WIDE_PROPS = 130
private const val LABEL = 100
private const val VISIBLE = 129
private const val SERIES = 70

/** Props 0..129 are Doubles, but [LABEL] is a buffered String, [VISIBLE] a Boolean, [SERIES] a buffered List<Double>. */
private class WideProps(
  @JvmField val numbers: DoubleArray,
  @JvmField val label: String,
  @JvmField val visible: Boolean,
  @JvmField val series: List<Double>,
)

private val SERIES_TYPE = TypeDescriptor.Parametrized(List::class.java, false, arrayOf(CommonDescriptors.DOUBLE_BOXED))

/** Visits only the props a commit touched, as a decoder for a view of many props should. */
private object WidePropsDecoder : ViewPropsDecoder<WideProps>(
  List(WIDE_PROPS) { index ->
    when (index) {
      LABEL -> ViewPropSpec("p$index", AnyType(CommonDescriptors.STRING).buffered())
      VISIBLE -> ViewPropSpec("p$index", AnyType(CommonDescriptors.BOOLEAN_BOXED))
      SERIES -> ViewPropSpec("p$index", AnyType(SERIES_TYPE).buffered())
      else -> ViewPropSpec("p$index", AnyType(CommonDescriptors.DOUBLE_BOXED))
    }
  },
) {
  private val defaults = WideProps(DoubleArray(WIDE_PROPS) { 1.0 }, "none", false, emptyList())

  override fun defaults() = defaults

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/views/ViewPropsCodec.h")
  private fun decode(baseHandle: Long, payloadLength: Int, releasedCount: Int, mode: Int): Long =
    stage(baseHandle, payloadLength, releasedCount, mode) { base, input ->
      val numbers = base.numbers.copyOf()
      var label = base.label
      var visible = base.visible
      var series = base.series
      var index = input.nextTouched(0)
      while (index >= 0) {
        when (index) {
          LABEL -> label = input.bufferedString(index, label, defaults.label)
          VISIBLE -> visible = input.boolean(index, visible, defaults.visible)
          SERIES -> series = input.buffered(index, series, defaults.series, SERIES_TYPE)
          else -> numbers[index] = input.double(index, numbers[index], defaults.numbers[index])
        }
        index = input.nextTouched(index + 1)
      }
      WideProps(numbers, label, visible, series)
    }

  override fun changedMask(old: WideProps, new: WideProps, out: PropsMask) {
    for (i in 0 until WIDE_PROPS) {
      if (old.numbers[i] != new.numbers[i]) out.set(i)
    }
    if (old.label != new.label) out.set(LABEL)
    if (old.visible != new.visible) out.set(VISIBLE)
    if (old.series !== new.series) out.set(SERIES)
  }
}

/** Reads only [VISIBLE], skipping whatever else a commit sets. */
private object VisibleOnlyDecoder : ViewPropsDecoder<Boolean>(WidePropsDecoder.props) {
  override fun defaults() = false

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/views/ViewPropsCodec.h")
  private fun decode(baseHandle: Long, payloadLength: Int, releasedCount: Int, mode: Int): Long =
    stage(baseHandle, payloadLength, releasedCount, mode) { base, input -> input.boolean(VISIBLE, base, false) }

  override fun changedMask(old: Boolean, new: Boolean, out: PropsMask) {
    if (old != new) out.set(VISIBLE)
  }
}

/** Views of more than 64 props: masks of several words, and decoders that visit only touched props. */
class ViewPropsManyPropsTest {
  companion object {
    init {
      ExpoHermes.ensureLoaded()
    }
  }

  private val runtime = HermesRuntime()
  private val codec = ViewPropsNatives.createCodec(WidePropsDecoder)
  private val handles = mutableListOf<Long>()

  @AfterTest
  fun tearDown() {
    handles.forEach(ViewPropsStage::release)
    ViewPropsNatives.destroyCodec(codec)
    runtime.close()
  }

  private fun commit(source: String, previous: Long = 0, codec: Long = this.codec): Long =
    ViewPropsNatives.stageForTesting(codec, runtime.evaluate("($source)"), previous).also {
      if (it != 0L) handles += it
    }

  private fun mount(handle: Long, mounted: MountedViewProps<WideProps>?) = WidePropsDecoder.mount(handle, mounted)

  @Test
  fun `props past the first 64 cross and are reported as changed`() {
    val first = commit("{ p3: 2.5 }")
    val mounted = mount(first, null)!!.new
    val second = commit("{ p65: 7, p100: 'hello', p129: true, p3: 2.5 }", first)

    val diff = mount(second, mounted)!!

    assertEquals(7.0, diff.newProps.numbers[65])
    assertEquals("hello", diff.newProps.label)
    assertEquals(true, diff.newProps.visible)
    assertEquals(2.5, diff.newProps.numbers[3])
    // p3 was sent again with the value it had, so it didn't change.
    assertEquals(listOf("p65", "p100", "p129"), diff.changedNames)
  }

  @Test
  fun `a reset past the first 64 props restores the default`() {
    val first = commit("{ p90: 3, p100: 'x' }")
    val mounted = mount(first, null)!!.new
    val second = commit("{ p90: null, p100: undefined }", first)

    val diff = mount(second, mounted)!!

    assertEquals(1.0, diff.newProps.numbers[90])
    assertEquals("none", diff.newProps.label)
    assertEquals(listOf("p90", "p100"), diff.changedNames)
  }

  @Test
  fun `a mount that skipped a commit compares the props it has`() {
    val a = commit("{ p1: 2, p2: 2 }")
    val mounted = mount(a, null)!!.new
    val b = commit("{ p1: 3 }", a)
    // `c` sets p1 back to what `a` had, and changes p120; the view never mounts `b`.
    val c = commit("{ p1: 2, p120: 5 }", b)

    val diff = mount(c, mounted)!!

    assertEquals(listOf("p120"), diff.changedNames)
  }

  @Test
  fun `raw scalars still apply when the props don't fit the bridge buffer`() {
    // 40,000 doubles take 320 KB, over the 256 KiB of the bridge buffer: every value takes the slow mode.
    val handle = commit("{ p70: Array.from({ length: 40000 }, (_, i) => i), p5: 4.5, p129: true, p100: 'big' }")

    val props = mount(handle, null)!!.newProps

    assertEquals(40_000, props.series.size)
    assertEquals(4.5, props.numbers[5])
    assertEquals(true, props.visible)
    assertEquals("big", props.label)
  }

  @Test
  fun `a decoder skips the props it doesn't read`() {
    val visibleOnly = ViewPropsNatives.createCodec(VisibleOnlyDecoder)
    try {
      val handle = commit("{ p0: 1, p70: [1, 2], p100: 'skipped', p128: 3, p129: true }", codec = visibleOnly)

      assertEquals(true, ViewPropsStage.get(handle))
    } finally {
      ViewPropsNatives.destroyCodec(visibleOnly)
    }
  }

  @Test
  fun `a commit that sets props to their current values stages nothing`() {
    val first = commit("{ p64: 9 }")

    assertEquals(0, commit("{ p64: 9 }", first))
    assertNull(mount(first, mount(first, null)!!.new))
  }
}
