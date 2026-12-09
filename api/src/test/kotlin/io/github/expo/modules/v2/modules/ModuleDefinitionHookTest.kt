package io.github.expo.modules.v2.modules

import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.types.codes
import io.github.expo.modules.v2.types.AnyType
import io.github.expo.modules.v2.types.CppType
import io.github.expo.modules.v2.types.TypeDescriptor
import io.github.expo.modules.v2.types.buffered
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotSame

/**
 * Pins the seam the compiler plugin generates into: a [ModuleDefinition] names the module, creates
 * it, and fills a [ModuleBuilder] with its exports.
 *
 * The definition here is written by hand in exactly the shape the plugin emits - a nested object - so
 * this test says what the generated code has to produce without needing the plugin, or a runtime, to
 * be involved. `ModuleRegistry.register(definition)` itself is exercised in `:test-app`, because
 * constructing a registry loads the native library.
 */
class ModuleDefinitionHookTest {
  private class Greeter : Module() {
    var count: Int = 0

    fun greet(name: String): String = "Hello, $name!"

    object Definition : ModuleDefinition<Greeter>(Greeter::class.java, "Greeter") {
      override fun createModule() = Greeter()

      override fun define(builder: ModuleBuilder) {
        builder.function(
          "greet",
          AnyType(TypeDescriptor.Simple(String::class.java, false)).buffered(),
          returns = AnyType(TypeDescriptor.Simple(String::class.java, false)).buffered(),
          methodName = "greet__trampoline\$ExpoModulesV2",
        )
        builder.property("count", AnyType(TypeDescriptor.Int), mutable = true)
      }
    }
  }

  @Test
  fun `the definition names the module and records its exports`() {
    assertEquals("Greeter", Greeter.Definition.name)
    assertEquals(Greeter::class.java, Greeter.Definition.moduleClass)

    val builder = ModuleBuilder().also(Greeter.Definition::define)

    val greet = builder.functions.single()
    assertEquals("greet", greet.jsName)
    assertEquals("greet__trampoline\$ExpoModulesV2", greet.methodName)
    // Both string values are buffered, so both code streams carry the transport flag.
    val buffered = CppType.STRING.code or CppType.USES_BUFFER
    assertEquals(buffered, greet.argTypes.single().codes.single())
    assertEquals(buffered, greet.returnType.codes.single())

    val count = builder.properties.single()
    assertEquals("count", count.jsName)
    assertEquals("getCount", count.getterName)
    assertEquals("setCount", count.setterName)
    assertEquals(CppType.INT.code, count.getterType.codes.single())
  }

  @Test
  fun `a definition without views lists none, and creates a new module each time`() {
    assertEquals(emptyList(), Greeter.Definition.views())
    assertNotSame(Greeter.Definition.createModule(), Greeter.Definition.createModule())
  }
}
