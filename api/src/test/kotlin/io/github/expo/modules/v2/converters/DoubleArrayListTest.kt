package io.github.expo.modules.v2.converters

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

class DoubleArrayListTest {
  @Test
  fun `behaves as a growable list of doubles`() {
    val list = DoubleArrayList(doubleArrayOf(1.0, 2.0))

    list.add(3.0)
    list.add(0, 0.5)
    list[1] = 1.5
    assertEquals(2.0, list.removeAt(2))

    assertEquals(listOf(0.5, 1.5, 3.0), list)
    assertEquals(list, listOf(0.5, 1.5, 3.0))
    assertEquals(listOf(0.5, 1.5, 3.0).hashCode(), list.hashCode())
  }

  @Test
  fun `grows past its initial array`() {
    val list = DoubleArrayList(DoubleArray(0))
    repeat(100) { list.add(it.toDouble()) }

    assertEquals((0 until 100).map { it.toDouble() }, list)
  }

  @Test
  fun `rejects an index outside the list`() {
    val list = DoubleArrayList(doubleArrayOf(1.0))

    assertFailsWith<IndexOutOfBoundsException> { list[1] }
    assertFailsWith<IndexOutOfBoundsException> { list.add(3, 2.0) }
  }
}
