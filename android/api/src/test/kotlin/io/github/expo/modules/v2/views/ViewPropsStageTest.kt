package io.github.expo.modules.v2.views

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

class ViewPropsStageTest {
  private val chunk = ViewPropsStage.SLOTS_PER_CHUNK

  @Test
  fun `get returns what put kept until it is released`() {
    val props = Any()
    val handle = ViewPropsStage.put(props)
    assertSame(props, ViewPropsStage.get(handle))
    ViewPropsStage.release(handle)
    assertNull(ViewPropsStage.get(handle))
  }

  @Test
  fun `a reused slot does not answer a stale handle`() {
    val stale = ViewPropsStage.put("old")
    ViewPropsStage.release(stale)
    val fresh = ViewPropsStage.put("new")
    try {
      assertNotEquals(stale, fresh)
      assertNull(ViewPropsStage.get(stale))
      assertEquals("new", ViewPropsStage.get(fresh))
    } finally {
      ViewPropsStage.release(fresh)
    }
  }

  @Test
  fun `releasing a handle twice, or one never given out, changes nothing`() {
    val handle = ViewPropsStage.put("kept")
    val sizeBefore = ViewPropsStage.size
    val other = ViewPropsStage.put("other")
    ViewPropsStage.release(other)
    ViewPropsStage.release(other)
    ViewPropsStage.release(handle + 1)
    assertEquals(sizeBefore, ViewPropsStage.size)
    assertEquals("kept", ViewPropsStage.get(handle))
    ViewPropsStage.release(handle)
  }

  @Test
  fun `chunks are freed once empty, all but the spares`() {
    val chunksBefore = ViewPropsStage.chunkCount
    val chunks = ViewPropsStage.MAX_SPARE_CHUNKS + 4
    val handles = List(chunk * chunks) { ViewPropsStage.put(it) }
    assertTrue(ViewPropsStage.chunkCount >= chunks)
    handles.forEachIndexed { index, handle -> assertEquals(index, ViewPropsStage.get(handle)) }

    handles.forEach(ViewPropsStage::release)
    val left = ViewPropsStage.chunkCount
    assertTrue(left <= maxOf(chunksBefore, ViewPropsStage.MAX_SPARE_CHUNKS), "chunks left: $left")
    handles.forEach { assertNull(ViewPropsStage.get(it)) }
  }

  @Test
  fun `a spare chunk is reused before a new one is made`() {
    // Fill and empty the spares first, so the next puts can only come from them.
    List(chunk * ViewPropsStage.MAX_SPARE_CHUNKS) { ViewPropsStage.put(it) }.forEach(ViewPropsStage::release)
    val chunksBefore = ViewPropsStage.chunkCount
    val handles = List(chunk * ViewPropsStage.MAX_SPARE_CHUNKS) { ViewPropsStage.put(it) }
    try {
      assertEquals(chunksBefore, ViewPropsStage.chunkCount)
    } finally {
      handles.forEach(ViewPropsStage::release)
    }
  }

  @Test
  fun `a chunk made again does not answer handles of the freed one`() {
    val first = List(chunk * 3) { ViewPropsStage.put("first $it") }
    first.forEach(ViewPropsStage::release)
    val second = List(chunk * 3) { ViewPropsStage.put("second $it") }
    try {
      first.forEach { assertNull(ViewPropsStage.get(it)) }
      second.forEachIndexed { index, handle -> assertEquals("second $index", ViewPropsStage.get(handle)) }
    } finally {
      second.forEach(ViewPropsStage::release)
    }
  }

  @Test
  fun `handles stay exact as doubles`() {
    val handles = List(chunk * 2) { ViewPropsStage.put(it) }
    try {
      handles.forEach { assertEquals(it, it.toDouble().toLong()) }
    } finally {
      handles.forEach(ViewPropsStage::release)
    }
  }
}
