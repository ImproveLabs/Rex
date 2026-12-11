package io.github.expo.modules.v2.testapp

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.testsupport.ExpoHermes
import io.github.expo.modules.v2.testsupport.HermesRuntime
import io.github.expo.modules.v2.types.AnyType
import io.github.expo.modules.v2.types.CommonDescriptors
import io.github.expo.modules.v2.types.TypeDescriptor
import io.github.expo.modules.v2.types.buffered
import io.github.expo.modules.v2.views.PropsMask
import io.github.expo.modules.v2.views.ViewPropSpec
import io.github.expo.modules.v2.views.ViewPropsDecoder
import io.github.expo.modules.v2.views.ViewPropsNatives
import io.github.expo.modules.v2.views.ViewPropsStage
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals

private data class GaugeProps(
  val value: Double? = 1.5,
  val label: String = "",
  val count: Int? = null,
  val on: Boolean? = true,
  val scale: Float? = null,
  val points: List<Double> = emptyList(),
)

private val GAUGE_POINTS_TYPE = TypeDescriptor.Parametrized(List::class.java, false, arrayOf(CommonDescriptors.DOUBLE_BOXED))

/** Nullable scalars between a buffered string and a buffered list, to exercise seek and skip. */
private object GaugePropsDecoder : ViewPropsDecoder<GaugeProps>(
  listOf(
    ViewPropSpec("value", AnyType(CommonDescriptors.DOUBLE_BOXED_NULL)),
    ViewPropSpec("label", AnyType(CommonDescriptors.STRING).buffered()),
    ViewPropSpec("count", AnyType(CommonDescriptors.INT_BOXED_NULL)),
    ViewPropSpec("on", AnyType(CommonDescriptors.BOOLEAN_BOXED_NULL)),
    ViewPropSpec("scale", AnyType(CommonDescriptors.FLOAT_BOXED_NULL)),
    ViewPropSpec("points", AnyType(GAUGE_POINTS_TYPE).buffered()),
  ),
) {
  private val defaults = GaugeProps()

  override fun defaults() = defaults

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/views/ViewPropsCodec.h")
  private fun decode(baseHandle: Long, payloadLength: Int, releasedCount: Int, mode: Int): Long =
    stage(baseHandle, payloadLength, releasedCount, mode) { props, input ->
      GaugeProps(
        value = input.slot(0, props.value, defaults.value, CommonDescriptors.DOUBLE_BOXED_NULL),
        label = input.bufferedString(1, props.label, defaults.label),
        count = input.slot(2, props.count, defaults.count, CommonDescriptors.INT_BOXED_NULL),
        on = input.slot(3, props.on, defaults.on, CommonDescriptors.BOOLEAN_BOXED_NULL),
        scale = input.slot(4, props.scale, defaults.scale, CommonDescriptors.FLOAT_BOXED_NULL),
        points = input.buffered(5, props.points, defaults.points, GAUGE_POINTS_TYPE),
      )
    }

  override fun changedMask(old: GaugeProps, new: GaugeProps, out: PropsMask) {
    if (old.value != new.value) out.set(0)
    if (old.label != new.label) out.set(1)
    if (old.count != new.count) out.set(2)
    if (old.on != new.on) out.set(3)
    if (old.scale != new.scale) out.set(4)
    if (old.points !== new.points) out.set(5)
  }
}

class ViewPropsNullableScalarTest {
  companion object {
    init {
      ExpoHermes.ensureLoaded()
    }
  }

  private val runtime = HermesRuntime()
  private val codec = ViewPropsNatives.createCodec(GaugePropsDecoder)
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

  private fun propsOf(handle: Long): GaugeProps = ViewPropsStage.get(handle) as GaugeProps

  @Test
  fun `nullable scalars arrive with their values`() {
    val h = commit("{ value: 2.5, label: 'x', count: 7, on: false, scale: 0.25, points: [1, 2] }")

    assertEquals(GaugeProps(2.5, "x", 7, false, 0.25f, listOf(1.0, 2.0)), propsOf(h))
  }

  @Test
  fun `null and undefined reset a nullable scalar to its default`() {
    val set = commit("{ value: 2.5, count: 7, on: false, scale: 0.25 }")
    val reset = commit("{ value: null, count: undefined, on: null, scale: null }", set)

    assertEquals(GaugeProps(), propsOf(reset))
  }

  @Test
  fun `a nullable scalar the commit doesn't set keeps its value`() {
    val first = commit("{ value: 2.5, count: 7 }")
    val second = commit("{ count: 8, label: 'y' }", first)

    assertEquals(GaugeProps(value = 2.5, count = 8, label = "y"), propsOf(second))
    val mounted = GaugePropsDecoder.mount(first, null)!!.new
    assertEquals(setOf("count", "label"), GaugePropsDecoder.mount(second, mounted)!!.changedNames.toSet())
  }

  @Test
  fun `a value that doesn't convert fails alone`() {
    val h = commit("{ value: 'not a number', count: 3 }")

    assertEquals(GaugeProps(count = 3), propsOf(h))
  }

  @Test
  fun `nullable scalars apply when the props overflow the bridge buffer`() {
    val h = commit("{ value: 2.5, count: 7, on: false, scale: 0.25, points: Array.from({ length: 40000 }, (_, i) => i) }")
    val props = propsOf(h)

    assertEquals(GaugeProps(2.5, "", 7, false, 0.25f, props.points), props)
    assertEquals(40000, props.points.size)
    assertEquals(39999.0, props.points.last())
  }
}
