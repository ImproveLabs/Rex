package io.github.expo.modules.v2.converters

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

class PrimitiveArrayListTest {
  @Test
  fun `IntArrayList behaves as a growable list of ints`() {
    val list = IntArrayList(intArrayOf(1, 2))
    list.add(3)
    list.add(0, 0)
    list[1] = 5
    assertEquals(2, list.removeAt(2))
    repeat(10) { list.add(it) }

    val expected = listOf(0, 5, 3) + (0 until 10)
    assertEquals(expected, list)
    assertEquals(expected.hashCode(), list.hashCode())
    assertFailsWith<IndexOutOfBoundsException> { list[list.size] }
  }

  @Test
  fun `LongArrayList behaves as a growable list of longs`() {
    val list = LongArrayList(longArrayOf(1L, 2L))
    list.add(3L)
    list.add(0, Long.MAX_VALUE)
    list[1] = 5L
    assertEquals(2L, list.removeAt(2))
    repeat(10) { list.add(it.toLong()) }

    val expected = listOf(Long.MAX_VALUE, 5L, 3L) + (0L until 10L)
    assertEquals(expected, list)
    assertEquals(expected.hashCode(), list.hashCode())
    assertFailsWith<IndexOutOfBoundsException> { list.add(list.size + 1, 0L) }
  }

  @Test
  fun `FloatArrayList behaves as a growable list of floats`() {
    val list = FloatArrayList(floatArrayOf(1f, 2f))
    list.add(3f)
    list.add(0, 0.5f)
    list[1] = 1.5f
    assertEquals(2f, list.removeAt(2))
    repeat(10) { list.add(it.toFloat()) }

    val expected = listOf(0.5f, 1.5f, 3f) + (0 until 10).map { it.toFloat() }
    assertEquals(expected, list)
    assertEquals(expected.hashCode(), list.hashCode())
    assertFailsWith<IndexOutOfBoundsException> { list[-1] }
  }
}

class PrimitiveArrayListMutationTest {
  @Test
  fun `stays consistent through a mix of changes`() {
    val list = IntArrayList(intArrayOf(1000, 2000, 3000))
    repeat(2) { list.sum() }

    list[0] = 1001
    list.add(1, 1500)
    list.add(4000)
    assertEquals(2000, list.removeAt(2))
    repeat(10) { list.add(5000 + it) }

    val expected = listOf(1001, 1500, 3000, 4000) + (5000 until 5010)
    assertEquals(expected, list)
    assertEquals(expected, list.toList())
    assertEquals(expected.hashCode(), list.hashCode())
  }

  @Test
  fun `iterator removes and detects concurrent changes`() {
    val list = LongArrayList(longArrayOf(1L, 2L, 3L, 4L))
    val iterator = list.iterator()
    while (iterator.hasNext()) {
      if (iterator.next() % 2L == 0L) iterator.remove()
    }
    assertEquals(listOf(1L, 3L), list)
    assertFailsWith<IllegalStateException> { list.iterator().remove() }

    assertFailsWith<ConcurrentModificationException> {
      for (value in list) list.add(value)
    }
    assertFailsWith<NoSuchElementException> { LongArrayList(LongArray(0)).iterator().next() }
  }

  @Test
  fun `clear empties the list and it can grow again`() {
    val list = FloatArrayList(floatArrayOf(1f, 2f, 3f))
    repeat(2) { list.sum() }
    list.clear()
    assertEquals(emptyList(), list)

    list.add(4f)
    list.add(5f)
    assertEquals(listOf(4f, 5f), list)
    assertEquals(4f, list[0])
  }

  @Test
  fun `primitive values cover only the elements, not the spare room`() {
    val list = DoubleArrayList(doubleArrayOf(1.0, 2.0))
    list.add(3.0)

    assertEquals(listOf(1.0, 2.0, 3.0), list.primitiveValues().toList())
  }
}
