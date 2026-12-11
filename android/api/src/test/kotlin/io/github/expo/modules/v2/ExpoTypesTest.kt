package io.github.expo.modules.v2

import io.github.expo.modules.v2.sharedobjects.sharedObjectDefinition
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

/**
 * An index is the only way a class reaches [ExpoTypes]: a generated one, or one built by hand with
 * [ExpoTypeIndex.of]. [ExpoTypes] is process-wide, so every class here is this test's own.
 */
class ExpoTypesTest {
  private class Indexed : SharedObject()

  private class Shared : SharedObject()

  private class Contested : SharedObject()

  private class Unknown : SharedObject()

  @Test
  fun `a hand-built index finds each entry by the class it describes`() {
    val definition = sharedObjectDefinition("Indexed", Indexed::class.java)
    val index = ExpoTypeIndex.of(definition)

    assertSame(definition, index.sharedObjectDefinitionOf(Indexed::class.java.name))
    assertNull(index.recordCodecOf(Indexed::class.java.name), "a shared object is not a record")
    assertNull(index.find(Unknown::class.java.name))

    assertFailsWith<IllegalArgumentException>("not registered yet") { ExpoTypes.sharedClassIdOf(Indexed::class.java) }
    ExpoTypes.register(index)
    assertSame(definition, definitionOf(Indexed::class.java))
  }

  @Test
  fun `a hand-built index takes descriptions only, each class once`() {
    assertFailsWith<IllegalArgumentException> { ExpoTypeIndex.of("not a description") }
    assertFailsWith<IllegalArgumentException> {
      ExpoTypeIndex.of(
        sharedObjectDefinition("Indexed", Indexed::class.java),
        sharedObjectDefinition("Again", Indexed::class.java),
      )
    }
  }

  @Test
  fun `indexes that overlap - the app's and a package's - share their entries`() {
    val definition = sharedObjectDefinition("Shared", Shared::class.java)
    val part = ExpoTypeIndex.of(definition)

    ExpoTypes.register(CombinedExpoTypeIndex(listOf(part)))
    ExpoTypes.register(CombinedExpoTypeIndex(listOf(ExpoTypeIndex.EMPTY, part)))
    ExpoTypes.register(part)

    assertSame(definition, definitionOf(Shared::class.java))
  }

  @Test
  fun `two indexes describing one class differently fail the lookup`() {
    ExpoTypes.register(ExpoTypeIndex.of(sharedObjectDefinition("First", Contested::class.java)))
    ExpoTypes.register(ExpoTypeIndex.of(sharedObjectDefinition("Second", Contested::class.java)))

    val error = assertFailsWith<IllegalArgumentException> {
      ExpoTypes.sharedClassIdOf(Contested::class.java)
    }
    assertTrue("two different" in error.message.orEmpty(), "unexpected message: ${error.message}")
  }

  @Test
  fun `SharedRef is built in`() {
    assertEquals("SharedRef", definitionOf(SharedRef::class.java).jsName)
  }

  /** The definition [ExpoTypes] resolves [sharedClass] to, giving the class its id if it has none yet. */
  private fun definitionOf(sharedClass: Class<out SharedObject>) =
    checkNotNull(ExpoTypes.sharedClassOrNull(sharedClass.also(ExpoTypes::sharedClassIdOf))).definition
}
