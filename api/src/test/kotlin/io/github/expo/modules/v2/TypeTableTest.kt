package io.github.expo.modules.v2

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertSame

class TypeTableTest {
  private data class Entry(val id: Int, val name: String)

  @Test
  fun `a class is resolved once and kept`() {
    val table = TypeTable<Entry>()

    val string = table.getOrAdd(String::class.java) { Entry(0, "String") }

    assertSame(string, table.getOrAdd(String::class.java) { error("made again") })
    assertSame(string, table[String::class.java])
    assertNull(table[Int::class.java])
  }

  @Test
  fun `classes are numbered from 1 in the order they are first needed, and kept`() {
    val table = NumberedTypeTable<Entry>()

    val string = table.getOrAdd(String::class.java) { Entry(it, "String") }
    val int = table.getOrAdd(Int::class.java) { Entry(it, "Int") }

    assertEquals(1, string.id)
    assertEquals(2, int.id)
    assertSame(string, table.getOrAdd(String::class.java) { error("made again") })
    assertSame(string, table[String::class.java])
    assertSame(int, table[2])
    assertNull(table[0], "0 is never an id")
    assertNull(table[-1])
    assertNull(table[3])
    assertNull(table[Long::class.java])
  }

  @Test
  fun `making an entry may resolve another class, which takes the next id`() {
    val table = NumberedTypeTable<Entry>()

    val outer = table.getOrAdd(String::class.java) { id ->
      table.getOrAdd(Int::class.java) { Entry(it, "Int") }
      Entry(id, "String")
    }

    assertEquals(1, outer.id)
    assertEquals(2, table[Int::class.java]?.id)
    assertSame(outer, table[1])
  }

  @Test
  fun `ids keep their entries as the table grows, also while an entry is being made`() {
    val table = NumberedTypeTable<Entry>()
    // `String[]`, `String[][]`, ...: as many distinct classes as needed.
    val classes = (1..100).map { java.lang.reflect.Array.newInstance(String::class.java, *IntArray(it)).javaClass }

    // The first entry resolves all the others while it is being made, so they grow the array under it.
    table.getOrAdd(classes.first()) { id ->
      classes.drop(1).forEach { clazz -> table.getOrAdd(clazz) { Entry(it, clazz.name) } }
      Entry(id, classes.first().name)
    }

    classes.forEachIndexed { index, clazz ->
      assertEquals(clazz.name, table[index + 1]?.name)
      assertEquals(index + 1, table[clazz]?.id)
    }
  }
}
