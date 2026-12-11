package io.github.expo.modules.v2.testapp

import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.module
import io.github.expo.modules.v2.modules.ModuleBuilder
import io.github.expo.modules.v2.modules.ModuleDefinition
import io.github.expo.modules.v2.testsupport.ExpoHermes
import io.github.expo.modules.v2.testsupport.HermesRuntime
import io.github.expo.modules.v2.types.AnyType
import io.github.expo.modules.v2.types.TypeDescriptor
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertSame

private class Counted : Module() {
  @Suppress("unused") // Called through JNI.
  fun answer(): Int = 42
}

/**
 * A definition written by hand in the shape the compiler plugin generates, which counts how often the
 * module is created and defined.
 */
private object CountedDefinition : ModuleDefinition<Counted>(Counted::class.java, "Counted") {
  var creates = 0
  var defines = 0

  override fun createModule(): Counted {
    creates++
    return Counted()
  }

  override fun define(builder: ModuleBuilder) {
    defines++
    builder.function("answer", returns = AnyType(TypeDescriptor.Int), methodName = "answer")
  }
}

/**
 * A module is registered by its definition's name and defined only when JavaScript first reads it,
 * once - an app registers every module it ships at startup, and touches few while it launches.
 */
class DeferredDefinitionTest {
  @BeforeTest
  fun load() {
    ExpoHermes.ensureLoaded()
    CountedDefinition.creates = 0
    CountedDefinition.defines = 0
  }

  @Test
  fun `a module is defined when JavaScript first reads it, and only then`() {
    HermesRuntime().use { runtime ->
      val module = Counted()
      assertEquals("Counted", runtime.moduleRegistry.register(CountedDefinition, module))
      assertEquals(0, CountedDefinition.defines, "registering does not define the module")

      assertEquals(42, runtime.evaluate("expo.modules.Counted.answer()").getInt())
      assertEquals(42, runtime.evaluate("expo.modules.Counted.answer()").getInt())
      assertEquals(1, CountedDefinition.defines)
      assertEquals(0, CountedDefinition.creates, "a module registered as an instance is not created")
    }
  }

  @Test
  fun `a definition registered on its own creates its module once, at registration`() {
    HermesRuntime().use { runtime ->
      assertEquals("Counted", runtime.moduleRegistry.register(CountedDefinition))
      assertEquals(1, CountedDefinition.creates)
      assertEquals(0, CountedDefinition.defines)

      // Listing the views reads the definition, never the module.
      assertEquals(emptyList(), runtime.moduleRegistry.views())
      assertEquals(42, runtime.evaluate("expo.modules.Counted.answer()").getInt())
      assertEquals(1, CountedDefinition.creates)
      assertSame(runtime.context.module<Counted>(), runtime.context.module<Counted>())
    }
  }
}
