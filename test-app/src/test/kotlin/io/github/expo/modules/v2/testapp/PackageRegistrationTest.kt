package io.github.expo.modules.v2.testapp

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.ExpoPackage
import io.github.expo.modules.v2.ExpoTypeIndex
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.modules.ModuleBuilder
import io.github.expo.modules.v2.modules.ModuleDefinition
import io.github.expo.modules.v2.sharedobjects.sharedObjectDefinition
import io.github.expo.modules.v2.testsupport.ExpoHermes
import io.github.expo.modules.v2.testsupport.HermesRuntime
import io.github.expo.modules.v2.types.AnyType
import io.github.expo.modules.v2.types.TypeDescriptor
import kotlin.test.Test
import kotlin.test.assertEquals

/** In no index but the package's own: only registering the package can make it reachable. */
private class Gadget : SharedObject() {
  @CalledFromNative
  fun name(): String = "gadget"
}

private class GadgetModule : Module() {
  @CalledFromNative
  fun create(): Gadget = Gadget()
}

/** Written by hand in the shape the plugin generates, so the package can name a class no index has. */
private object GadgetModuleDefinition : ModuleDefinition<GadgetModule>(GadgetModule::class.java, "Gadgets") {
  override fun createModule() = GadgetModule()

  override fun define(builder: ModuleBuilder) {
    builder.function("create", returns = AnyType(TypeDescriptor.Simple(Gadget::class.java, false)))
  }
}

/** What a host does with each entry of `discoveredExpoPackages()`: one call for modules and types. */
class PackageRegistrationTest {
  init {
    ExpoHermes.ensureLoaded()
  }

  private val gadgets = ExpoPackage(
    modules = listOf(GadgetModuleDefinition),
    types = ExpoTypeIndex.of(
      sharedObjectDefinition("Gadget", Gadget::class.java) {
        function("name", returns = AnyType(TypeDescriptor.Simple(String::class.java, false)))
      },
    ),
  )

  @Test
  fun `registering a package registers its modules and its types`() {
    HermesRuntime().use { runtime ->
      assertEquals(listOf("Gadgets"), runtime.moduleRegistry.register(gadgets))
      assertEquals("gadget", runtime.evaluateAsString("expo.modules.Gadgets.create().name()"))
    }

    // The types are process-wide: a second runtime registers the same package without a conflict.
    HermesRuntime().use { runtime ->
      assertEquals(listOf("Gadgets"), runtime.moduleRegistry.register(gadgets))
      assertEquals("gadget", runtime.evaluateAsString("expo.modules.Gadgets.create().name()"))
    }
  }
}
