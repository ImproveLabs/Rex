package io.github.expo.modules.v2.testapp

import io.github.expo.modules.v2.Buffer
import io.github.expo.modules.v2.BufferMode
import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.moduleDefinitionOf
import io.github.expo.modules.v2.testsupport.ExpoHermes
import io.github.expo.modules.v2.testsupport.HermesRuntime
import kotlin.test.Test
import kotlin.test.assertEquals

/**
 * Lists of doubles, ints, longs and floats decode into primitive-array lists. Returned as they are,
 * they are written back in one block; changed first, they still write every element they hold.
 */
@ExpoModule
private class PrimitiveLists : Module() {
  @JS
  fun doubles(values: List<Double>): List<Double> = values

  @JS
  fun ints(values: List<Int>): List<Int> = values

  @JS
  fun longs(values: List<Long>): List<Long> = values

  @JS
  fun floats(values: List<Float>): List<Float> = values

  /** Reads the list a few times before writing it back. */
  @JS
  fun readThenReturn(values: List<Double>): List<Double> {
    repeat(3) { values.sum() }
    return values
  }

  /** Grows the list past its decoded array, so the backing array has spare room. */
  @JS
  fun appended(values: MutableList<Int>, extra: Int): List<Int> {
    values.add(extra)
    return values
  }

  @JS
  fun withoutFirst(values: MutableList<Double>): List<Double> {
    values.removeAt(0)
    return values
  }

  @JS
  @BufferMode(Buffer.NO)
  fun doublesDirect(values: List<Double>): List<Double> = values

  /** Decoded on the buffer, returned through JNI. */
  @JS(name = "intsToJni")
  fun intsToJni(values: List<Int>): Any = values
}

class PrimitiveListTest {
  companion object {
    init {
      ExpoHermes.ensureLoaded()
    }
  }

  private fun withLists(block: (HermesRuntime) -> Unit) {
    HermesRuntime().use { runtime ->
      runtime.moduleRegistry.register(moduleDefinitionOf<PrimitiveLists>())
      block(runtime)
    }
  }

  private fun HermesRuntime.json(script: String): String = evaluateAsString("JSON.stringify($script)")

  @Test
  fun `a decoded list returned unchanged comes back whole`() = withLists { runtime ->
    assertEquals("[1.5,-2.25,3]", runtime.json("expo.modules.PrimitiveLists.doubles([1.5, -2.25, 3])"))
    assertEquals("[1,-2,2147483647]", runtime.json("expo.modules.PrimitiveLists.ints([1, -2, 2147483647])"))
    assertEquals("[1,-2,9007199254740991]", runtime.json("expo.modules.PrimitiveLists.longs([1, -2, 9007199254740991])"))
    assertEquals("[0.5,-1.25]", runtime.json("expo.modules.PrimitiveLists.floats([0.5, -1.25])"))
    assertEquals("[]", runtime.json("expo.modules.PrimitiveLists.doubles([])"))
  }

  @Test
  fun `a list read several times before it is returned comes back whole`() = withLists { runtime ->
    assertEquals("[1,2,3]", runtime.json("expo.modules.PrimitiveLists.readThenReturn([1, 2, 3])"))
  }

  @Test
  fun `a list changed before it is returned writes only its elements`() = withLists { runtime ->
    assertEquals("[1,2,3,4]", runtime.json("expo.modules.PrimitiveLists.appended([1, 2, 3], 4)"))
    assertEquals("[7]", runtime.json("expo.modules.PrimitiveLists.appended([], 7)"))
    assertEquals("[2,3]", runtime.json("expo.modules.PrimitiveLists.withoutFirst([1, 2, 3])"))
  }

  @Test
  fun `a decoded list crosses through JNI too`() = withLists { runtime ->
    assertEquals("[1.5,2]", runtime.json("expo.modules.PrimitiveLists.doublesDirect([1.5, 2])"))
    assertEquals("[4,5]", runtime.json("expo.modules.PrimitiveLists.intsToJni([4, 5])"))
  }
}
