package io.github.expo.modules.v2.testapp

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.Enumerable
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
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

enum class CardAlign : Enumerable { START, CENTER, END }

private data class CardProps(
  val title: String = "Untitled",
  val radius: Double = 4.0,
  val tags: List<String> = emptyList(),
  val align: CardAlign = CardAlign.START,
  val points: List<Double> = emptyList(),
  val corner: CardAlign = CardAlign.START,
)

// The descriptors, hoisted as a `@ViewProps` class hoists them into its `type$N` fields.
private val STRING_LIST_TYPE = TypeDescriptor.Parametrized(List::class.java, false, arrayOf(CommonDescriptors.STRING))
private val CARD_ALIGN_TYPE = TypeDescriptor.Simple(CardAlign::class.java, false)
private val DOUBLE_LIST_TYPE = TypeDescriptor.Parametrized(List::class.java, false, arrayOf(CommonDescriptors.DOUBLE_BOXED))

/** By hand, in the shape a `@ViewProps` class would generate. */
private object CardPropsDecoder : ViewPropsDecoder<CardProps>(
  listOf(
    ViewPropSpec("title", AnyType(CommonDescriptors.STRING)),
    ViewPropSpec("radius", AnyType(CommonDescriptors.DOUBLE_BOXED)),
    ViewPropSpec("tags", AnyType(STRING_LIST_TYPE).buffered()),
    ViewPropSpec("align", AnyType(CARD_ALIGN_TYPE)),
    ViewPropSpec("points", AnyType(DOUBLE_LIST_TYPE).buffered()),
    ViewPropSpec("corner", AnyType(CARD_ALIGN_TYPE).buffered()),
  ),
) {
  const val TITLE = 0
  const val RADIUS = 1
  const val TAGS = 2
  const val ALIGN = 3
  const val POINTS = 4
  const val CORNER = 5

  private val defaults = CardProps()

  override fun defaults() = defaults

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/views/ViewPropsCodec.h")
  private fun decode(baseHandle: Long, payloadLength: Int, releasedCount: Int, mode: Int): Long =
    stage(baseHandle, payloadLength, releasedCount, mode) { props, input ->
    CardProps(
      title = input.slot(TITLE, props.title, defaults.title, CommonDescriptors.STRING),
      radius = input.double(RADIUS, props.radius, defaults.radius),
      tags = input.buffered(TAGS, props.tags, defaults.tags, STRING_LIST_TYPE),
      align = input.slot(ALIGN, props.align, defaults.align, CARD_ALIGN_TYPE),
      points = input.buffered(POINTS, props.points, defaults.points, DOUBLE_LIST_TYPE),
      corner = input.buffered(CORNER, props.corner, defaults.corner, CARD_ALIGN_TYPE),
    )
  }

  override fun changedMask(old: CardProps, new: CardProps, out: PropsMask) {
    if (old.title != new.title) out.set(TITLE)
    if (old.radius != new.radius) out.set(RADIUS)
    if (old.tags !== new.tags) out.set(TAGS)
    if (old.align != new.align) out.set(ALIGN)
    if (old.points !== new.points) out.set(POINTS)
    if (old.corner != new.corner) out.set(CORNER)
  }
}

/**
 * Runs JavaScript props objects through the native codec - what `cloneProps` runs on
 * Android - and mounts them the way the UI thread does, against Hermes and without React Native.
 */
class ViewPropsCodecTest {
  companion object {
    init {
      ExpoHermes.ensureLoaded()
    }
  }

  private val runtime = HermesRuntime()
  private val codec = ViewPropsNatives.createCodec(CardPropsDecoder)
  private val handles = mutableListOf<Long>()

  @AfterTest
  fun tearDown() {
    handles.forEach(ViewPropsStage::release)
    ViewPropsNatives.destroyCodec(codec)
    runtime.close()
  }

  /** Commits [source] on top of [previous], as `cloneProps` does. 0 when no prop of the view changed. */
  private fun commit(source: String, previous: Long = 0): Long =
    ViewPropsNatives.stageForTesting(codec, runtime.evaluate("($source)"), previous).also {
      if (it != 0L) handles += it
    }

  /** Mounts the props of [handle] as the UI thread does. */
  private fun mount(handle: Long, mounted: MountedViewProps<CardProps>?) = CardPropsDecoder.mount(handle, mounted)

  @Test
  fun `a new view mounts the props React set over the defaults`() {
    val diff = mount(commit("{ title: 'Card', tags: ['a', 'b'] }"), null)!!

    assertEquals(CardProps(title = "Card", tags = listOf("a", "b")), diff.newProps)
    assertTrue(diff.isInitial)
    assertEquals(listOf("title", "radius", "tags", "align", "points", "corner"), diff.changedNames)
  }

  @Test
  fun `props that are not the view's own are not encoded`() {
    // Base view props such as `opacity` are React Native's; with none of the view's own, nothing is
    // encoded and the props keep what they had.
    assertEquals(0, commit("{ opacity: 0.5, testID: 'x' }"))
    val created = commit("{ title: 'Card' }")
    assertEquals(0, commit("{ opacity: 0.5 }", created))
  }

  @Test
  fun `prop names are found however Hermes stores them`() {
    // A computed name is built at run time, so Hermes keeps it as UTF-16. Non-ASCII and long names
    // are read through `utf8`; none of them is an own prop.
    val longName = "x".repeat(80)
    val handle = commit("{ ['ti' + 'tle']: 'Card', ['rad'.concat('ius')]: 2, 'żółw': 1, $longName: 1 }")
    assertEquals(CardProps(title = "Card", radius = 2.0), mount(handle, null)!!.newProps)
  }

  @Test
  fun `a mount brings the changes of commits that never mounted`() {
    val first = commit("{ title: 'Card' }")
    val mounted = mount(first, null)!!.new
    val skipped = commit("{ title: 'New card' }", first)
    val latest = commit("{ radius: 8 }", skipped)

    val diff = mount(latest, mounted)!!

    assertEquals(CardProps(title = "New card", radius = 8.0), diff.newProps)
    assertTrue(diff.changed(CardPropsDecoder.TITLE))
    assertTrue(diff.changed("radius"))
    assertFalse(diff.changed(CardPropsDecoder.TAGS))
    assertEquals("Card", diff.oldProps?.title)
  }

  @Test
  fun `a mount reports only what changed since the mounted props`() {
    val first = commit("{ title: 'Card', tags: ['a'] }")
    val mounted = mount(first, null)!!.new

    // Mounting the same props again finds nothing to do.
    assertNull(mount(first, mounted))
    val diff = mount(commit("{ tags: ['a', 'b'] }", first), mounted)!!
    assertEquals(listOf("tags"), diff.changedNames)
  }

  @Test
  fun `null resets a prop to its default`() {
    val created = commit("{ title: 'Card', radius: 10 }")
    val mounted = mount(created, null)!!.new

    val diff = mount(commit("{ title: null }", created), mounted)!!

    assertEquals(CardProps(radius = 10.0), diff.newProps)
    assertEquals(listOf("title"), diff.changedNames)
  }

  @Test
  fun `a value that does not encode changes nothing`() {
    val created = commit("{ title: 'Card' }")

    assertEquals(0, commit("{ radius: 'not a number' }", created))
  }

  @Test
  fun `a handle stops resolving once its props are freed`() {
    val handle = commit("{ title: 'Card' }")
    val next = commit("{ title: 'Next' }", handle)
    assertNotEquals(handle, next)

    // Fabric frees props a later commit replaced. The next commit that stages props releases them;
    // their mount item finds nothing, and the view waits for the later one.
    handles -= handle
    ViewPropsNatives.releaseForTesting(handle)
    val sizeBefore = ViewPropsStage.size
    val other = commit("{ radius: 2 }")

    assertEquals(sizeBefore, ViewPropsStage.size)
    assertNull(mount(handle, null))
    assertEquals("Next", mount(next, null)!!.newProps.title)
    assertEquals(2.0, mount(other, null)!!.newProps.radius)
  }

  @Test
  fun `slot and buffered props cross together`() {
    val handle = commit("{ title: 'Card', radius: 2.5, tags: ['a'], align: 'CENTER', points: [1, 2], corner: 'END' }")

    assertEquals(
      CardProps(
        title = "Card",
        radius = 2.5,
        tags = listOf("a"),
        align = CardAlign.CENTER,
        points = listOf(1.0, 2.0),
        corner = CardAlign.END,
      ),
      mount(handle, null)!!.newProps,
    )
  }

  @Test
  fun `a value Kotlin can't convert fails alone`() {
    val created = commit("{ title: 'Card' }")

    // An unknown enum entry encodes as a string and fails only in its converter: in a slot and in
    // the buffer, where the values after it must still be read.
    val handle = commit("{ align: 'nowhere', corner: 'nowhere', title: 'New', tags: ['x'], points: [3] }", created)

    assertEquals(
      CardProps(title = "New", tags = listOf("x"), points = listOf(3.0)),
      mount(handle, null)!!.newProps,
    )
  }

  @Test
  fun `a commit whose props all fail still releases the handles it took`() {
    val handle = commit("{ title: 'Card' }")
    handles -= handle
    ViewPropsNatives.releaseForTesting(handle)
    val sizeBefore = ViewPropsStage.size

    // No prop of the commit converts, so no new props are staged, and the handle is still released.
    assertEquals(0, commit("{ radius: 'not a number' }"))

    assertEquals(sizeBefore - 1, ViewPropsStage.size)
  }

  @Test
  fun `a prop that fails in Kotlin keeps its value`() {
    val created = commit("{ align: 'END' }")

    // Nothing changed, so nothing is staged: the view keeps the props of `created`.
    assertEquals(0, commit("{ align: 'nowhere' }", created))
    assertEquals(CardAlign.END, mount(created, null)!!.newProps.align)
  }

  @Test
  fun `buffered props that don't fit the bridge buffer still apply`() {
    // 40,000 doubles take 320 KB, over the 256 KiB of the bridge buffer.
    val handle = commit(
      "{ points: Array.from({ length: 40000 }, (_, i) => i), tags: ['a'], title: 'Big', corner: 'CENTER' }",
    )

    val props = mount(handle, null)!!.newProps
    assertEquals(40_000, props.points.size)
    assertEquals(39_999.0, props.points.last())
    assertEquals(listOf("a"), props.tags)
    assertEquals("Big", props.title)
    assertEquals(CardAlign.CENTER, props.corner)
  }

  @Test
  fun `handles released with an overflowing commit are released`() {
    val handle = commit("{ title: 'Card' }")
    handles -= handle
    ViewPropsNatives.releaseForTesting(handle)
    val sizeBefore = ViewPropsStage.size

    commit("{ points: Array.from({ length: 40000 }, (_, i) => i) }")

    // One released, one staged.
    assertEquals(sizeBefore, ViewPropsStage.size)
    assertNull(mount(handle, null))
  }

  @Test
  fun `an unset slot prop keeps its value and null resets it`() {
    val created = commit("{ radius: 9, align: 'END' }")
    val next = commit("{ title: 'x' }", created)
    assertEquals(CardProps(title = "x", radius = 9.0, align = CardAlign.END), mount(next, null)!!.newProps)

    val reset = commit("{ radius: null, align: undefined }", next)
    assertEquals(CardProps(title = "x"), mount(reset, null)!!.newProps)
  }
}
