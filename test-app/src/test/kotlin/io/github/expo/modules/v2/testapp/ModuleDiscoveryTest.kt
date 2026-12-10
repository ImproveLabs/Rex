package io.github.expo.modules.v2.testapp

import io.github.expo.modules.v2.ExpoModule
import io.github.expo.modules.v2.ExpoSharedObject
import io.github.expo.modules.v2.JS
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.SharedRef
import io.github.expo.modules.v2.discoveredExpoPackages
import io.github.expo.modules.v2.discoveredExpoTypes
import io.github.expo.modules.v2.module
import io.github.expo.modules.v2.moduleDefinitionOf
import io.github.expo.modules.v2.testsupport.ExpoHermes
import io.github.expo.modules.v2.testsupport.HermesRuntime
import kotlin.test.Test
import kotlin.test.assertContains
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

@ExpoModule(name = "Discovered")
private object DiscoveredModule : Module() {
  @JS
  fun answer(): Int = 42
}

/** A `class` rather than an `object`, so its definition creates it with its no-argument constructor. */
@ExpoModule(name = "DiscoveredClass")
private class DiscoveredClassModule : Module() {
  @JS
  fun answer(): Int = 7
}

/** Nothing names it: `hidden()` returns it as the base `SharedRef<String>`. */
@ExpoSharedObject
private class HiddenRef(value: String) : SharedRef<String>(value) {
  @JS
  fun answer(): Int = 9
}

/** Not annotated, so in no index: nothing can describe it. */
private class UndescribedRef(value: String) : SharedRef<String>(value)

@ExpoModule(name = "Hiding")
private object HidingModule : Module() {
  @JS
  fun hidden(): SharedRef<String> = HiddenRef("hidden")

  @JS
  fun undescribed(): SharedRef<String> = UndescribedRef("undescribed")
}

/** Every module `discoveredExpoPackages()` found, across its packages. */
private fun discoveredModules() = discoveredExpoPackages().values.flatMap { it.modules }

/**
 * `discoveredExpoPackages()` through the real Gradle compilation, not the compiler test framework:
 * the plugin is on this source set's compiler classpath the way a consuming app has it.
 */
class ModuleDiscoveryTest {
  @Test
  fun `groups this compilation's modules under its package name`() {
    assertEquals(setOf("test-app"), discoveredExpoPackages().keys)
  }

  @Test
  fun `lists the definition of every ExpoModule of this compilation`() {
    val modules = discoveredModules()

    assertContains(modules, moduleDefinitionOf<DiscoveredModule>())
    // Modules the other test files declare are part of the same compilation, so they show up too.
    assertContains(modules.map { it.moduleClass.name }, "io.github.expo.modules.v2.testapp.DefaultsModule")
    assertEquals(modules.size, modules.distinct().size, "no module is listed twice")
  }

  @Test
  fun `a discovered module registers and answers from JavaScript`() {
    ExpoHermes.ensureLoaded()

    val discovered = discoveredModules().single { it.moduleClass == DiscoveredModule::class.java }

    HermesRuntime().use { runtime ->
      assertEquals("Discovered", runtime.moduleRegistry.register(discovered))
      assertSame(DiscoveredModule, runtime.context.module<DiscoveredModule>())
      assertEquals(42, runtime.evaluate("globalThis.expo.modules.Discovered.answer()").getInt())
    }
  }

  @Test
  fun `a discovered class module is created by its definition`() {
    ExpoHermes.ensureLoaded()

    // The way a host creates it: no reflection, the definition calls the constructor.
    val discovered = discoveredModules().single { it.moduleClass == DiscoveredClassModule::class.java }

    HermesRuntime().use { runtime ->
      runtime.moduleRegistry.register(discovered)
      assertTrue(runtime.context.module<DiscoveredClassModule>() is DiscoveredClassModule)
      assertEquals(7, runtime.evaluate("globalThis.expo.modules.DiscoveredClass.answer()").getInt())
    }
  }

  @Test
  fun `a shared object that crosses as a supertype is looked up in the discovered index`() {
    ExpoHermes.ensureLoaded()

    // The index finds a class by the name `Class.getName` gives it.
    val discovered = discoveredExpoTypes()
    assertSame(HiddenRef.`SharedObjectDefinition$ExpoModulesV2`, discovered.sharedObjectDefinitionOf(HiddenRef::class.java.name))
    assertNull(discovered.sharedObjectDefinitionOf(UndescribedRef::class.java.name))

    HermesRuntime().use { runtime ->
      registerDiscoveredTypes()
      runtime.moduleRegistry.register(moduleDefinitionOf<HidingModule>())

      // No signature names HiddenRef: the registry looks it up when the instance crosses.
      assertEquals(9, runtime.evaluate("expo.modules.Hiding.hidden().answer()").getInt())

      // A class no index has fails, saying how to register it.
      val message = runtime.evaluate(
        "try { expo.modules.Hiding.undescribed(); 'no error' } catch (e) { e.message }",
      ).getString()
      assertContains(message, "UndescribedRef is not a registered shared object class, and no registered index has it")
    }
  }
}
