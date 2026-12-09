package io.github.expo.modules.v2.testapp

import io.github.expo.modules.v2.Record
import io.github.expo.modules.v2.ViewProps
import io.github.expo.modules.v2.testsupport.ExpoHermes
import io.github.expo.modules.v2.testsupport.HermesRuntime
import io.github.expo.modules.v2.views.MountedViewProps
import io.github.expo.modules.v2.views.ViewPropsNatives
import io.github.expo.modules.v2.views.ViewPropsStage
import io.github.expo.modules.v2.views.viewPropsDecoderFor
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotSame
import kotlin.test.assertSame
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

@Record
data class BadgeShadow(val radius: Double, val color: String)

enum class BadgeTint { LIGHT, DARK }

/** Crosses as its `Int`, raw, and is converted from it. */
enum class BadgeWeight(val value: Int) { REGULAR(400), BOLD(700) }

/** Props whose decoder the compiler plugin generates, with one prop of each way a prop is read. */
@ViewProps
data class BadgeProps(
  val title: String = "Badge",
  val radius: Double = 4.0,
  val count: Int? = null,
  val tint: BadgeTint = BadgeTint.LIGHT,
  val weight: BadgeWeight = BadgeWeight.REGULAR,
  val delay: Duration = Duration.ZERO,
  val shadow: BadgeShadow? = null,
  val points: List<Double> = emptyList(),
) {
  /** Declared in the body, after the constructor's props. */
  val note: String = "none"
}

/** The generated decoder, run by the real native codec on desktop Hermes. */
class ViewPropsGeneratedTest {
  companion object {
    init {
      ExpoHermes.ensureLoaded()
      registerDiscoveredTypes()
    }
  }

  private val decoder = viewPropsDecoderFor<BadgeProps>()
  private val runtime = HermesRuntime()
  private val codec = ViewPropsNatives.createCodec(decoder)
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

  private fun propsOf(handle: Long): BadgeProps = ViewPropsStage.get(handle) as BadgeProps

  private fun mount(handle: Long, mounted: MountedViewProps<BadgeProps>?) = decoder.mount(handle, mounted)

  @Test
  fun `the props are declared in order`() {
    assertEquals(
      listOf("title", "radius", "count", "tint", "weight", "delay", "shadow", "points", "note"),
      decoder.props.map { it.name },
    )
  }

  @Test
  fun `every prop arrives with its value`() {
    val handle = commit(
      """{ title: 'New', radius: 8, count: 3, tint: 'DARK', weight: 700, delay: 1.5,
           shadow: { radius: 2, color: 'red' }, points: [1, 2.5], note: 'set' }""",
    )

    val props = propsOf(handle)
    assertEquals(
      BadgeProps("New", 8.0, 3, BadgeTint.DARK, BadgeWeight.BOLD, 1.5.seconds, BadgeShadow(2.0, "red"), listOf(1.0, 2.5)),
      props,
    )
    assertEquals("set", props.note)
  }

  @Test
  fun `a commit copies the props it is built on and keeps the ones it doesn't set`() {
    val first = commit("{ title: 'One', count: 1, note: 'kept' }")
    val second = commit("{ radius: 9 }", first)

    val props = propsOf(second)
    assertEquals(BadgeProps(title = "One", radius = 9.0, count = 1), props)
    assertEquals("kept", props.note)
    // A new object: the props of the first commit are never changed.
    assertNotSame(propsOf(first), props)
    assertEquals(4.0, propsOf(first).radius)
  }

  @Test
  fun `null and undefined reset a prop to its default`() {
    val set = commit("{ title: 'One', count: 1, tint: 'DARK', delay: 2, shadow: { radius: 1, color: 'b' }, note: 'x' }")
    val reset = commit("{ title: null, count: null, tint: undefined, delay: null, shadow: null, note: null }", set)

    val props = propsOf(reset)
    assertEquals(BadgeProps(), props)
    assertEquals("none", props.note)
  }

  @Test
  fun `only the props whose values change are reported`() {
    val first = commit("{ title: 'One', radius: 2 }")
    val mounted = mount(first, null)!!.new

    // The same values again change nothing.
    assertEquals(0L, commit("{ title: 'One', radius: 2 }", first))

    val second = commit("{ title: 'One', radius: 3, weight: 700 }", first)
    assertEquals(listOf("radius", "weight"), mount(second, mounted)!!.changedNames)
  }

  @Test
  fun `a view that skipped a commit compares its props`() {
    val first = commit("{ title: 'One' }")
    val mounted = mount(first, null)!!.new
    val skipped = commit("{ radius: 5 }", first)
    val latest = commit("{ count: 2 }", skipped)

    // `latest` was built on `skipped`, which the view never mounted: the generated changedMask finds
    // what differs from the props the view has.
    assertEquals(listOf("radius", "count"), mount(latest, mounted)!!.changedNames)
  }

  @Test
  fun `a value that doesn't convert fails alone`() {
    val first = commit("{ tint: 'DARK', weight: 700 }")
    val second = commit("{ tint: 'PURPLE', weight: 1, title: 'Still' }", first)

    val props = propsOf(second)
    assertEquals(BadgeTint.DARK, props.tint)
    assertEquals(BadgeWeight.BOLD, props.weight)
    assertEquals("Still", props.title)
  }

  @Test
  fun `the props apply when they overflow the bridge buffer`() {
    val handle = commit("{ title: 'Big', delay: 0.5, points: Array.from({ length: 40000 }, (_, i) => i) }")

    val props = propsOf(handle)
    assertEquals("Big", props.title)
    assertEquals(0.5.seconds, props.delay)
    assertEquals(40000, props.points.size)
    assertEquals(39999.0, props.points.last())
  }

  @Test
  fun `the defaults are made once`() {
    assertSame(decoder.defaults(), decoder.defaults())
    assertEquals(BadgeProps(), decoder.defaults())
  }
}
