package io.github.expo.modules.v2.sharedobjects

import io.github.expo.modules.v2.ExpoTypeIndex
import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.modules.ModuleBuilder
import io.github.expo.modules.v2.types.AnyType
import io.github.expo.modules.v2.types.TypeDescriptor
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * Shared object classes reach the registry through an index of their definitions, looked up the first
 * time a class is needed - nothing registers itself when its class loads. The definitions and index
 * here are written by hand in the shape the compiler plugin generates.
 */
class SharedObjectRegistryTest {
  private class Node : SharedObject()

  private class Leaf : SharedObject()

  private class NeverIndexed : SharedObject()

  /** Names itself and [Leaf]: describing it asks for both ids. */
  private object NodeDefinition : SharedObjectDefinition(Node::class.java, "Node", reportsMemoryPressure = false) {
    var defines = 0

    override fun define(builder: ModuleBuilder) {
      defines++
      SharedObjectRegistry.classIdFor(Node::class.java)
      SharedObjectRegistry.classIdFor(Leaf::class.java)
      builder.function("count", returns = AnyType(TypeDescriptor.Int), methodName = "count")
    }
  }

  private object LeafDefinition : SharedObjectDefinition(Leaf::class.java, "Leaf", reportsMemoryPressure = false) {
    override fun define(builder: ModuleBuilder) = Unit
  }

  // One index for the whole class: the registry is process-wide, and JUnit makes an instance per test.
  private companion object {
    val lookups = mutableListOf<String>()

    val index = object : ExpoTypeIndex() {
      override fun find(className: String): Any? {
        lookups += className
        return when (className) {
          Node::class.java.name -> NodeDefinition
          Leaf::class.java.name -> LeafDefinition
          else -> null
        }
      }
    }
  }

  @Test
  fun `a class is looked up in the index the first time it is needed, and described only then`() {
    ExpoTypes.register(index)
    lookups.removeAll { it != Node::class.java.name && it != Leaf::class.java.name }
    assertEquals(emptyList(), lookups, "registering the index looks nothing up")

    val id = SharedObjectRegistry.classIdFor(Node::class.java).value
    assertEquals(listOf(Node::class.java.name), lookups)
    assertEquals(id, SharedObjectRegistry.classIdFor(Node::class.java).value)
    assertEquals(1, lookups.size, "a registered class is not looked up again")
    assertNull(SharedObjectRegistry.entryOrNull(Leaf::class.java), "nothing else is registered")
    assertEquals(0, NodeDefinition.defines, "looking it up does not describe it")

    // Describing Node asks for Leaf's id, which is looked up then.
    val entry = checkNotNull(SharedObjectRegistry.entryOrNull(Node::class.java))
    assertEquals("count", entry.definition.functions.single().jsName)
    entry.definition
    assertEquals(1, NodeDefinition.defines, "described once, on first use")
    assertNotNull(SharedObjectRegistry.entryOrNull(Leaf::class.java))
  }

  @Test
  fun `a class no index has is not registered, and nothing loads it into the registry`() {
    ExpoTypes.register(index)
    val error = assertFailsWith<IllegalArgumentException> {
      SharedObjectRegistry.classIdFor(NeverIndexed::class.java)
    }
    assertTrue("no registered index has it" in error.message.orEmpty(), "unexpected message: ${error.message}")
    assertNull(SharedObjectRegistry.entryOrNull(NeverIndexed::class.java))
  }
}
