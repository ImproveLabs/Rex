package io.github.expo.modules.v2.testapp

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.ExpoPackage
import io.github.expo.modules.v2.ExpoTypeIndex
import io.github.expo.modules.v2.ExpoTypes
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

/** In no generated index: only the index the test registers makes it reachable. */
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

/**
 * What a host does at startup: registers the types once - `discoveredExpoTypes()`, here an index
 * written by hand - then each entry of `discoveredExpoPackages()` in every runtime.
 */
class PackageRegistrationTest {
  init {
    ExpoHermes.ensureLoaded()
    ExpoTypes.register(
      ExpoTypeIndex.of(
        sharedObjectDefinition("Gadget", Gadget::class.java) {
          function("name", returns = AnyType(TypeDescriptor.Simple(String::class.java, false)))
        },
      ),
    )
  }

  private val gadgets = ExpoPackage(modules = listOf(GadgetModuleDefinition))

  @Test
  fun `registering a package registers its modules`() {
    HermesRuntime().use { runtime ->
      assertEquals(listOf("Gadgets"), runtime.moduleRegistry.register(gadgets))
      assertEquals("gadget", runtime.evaluateAsString("expo.modules.Gadgets.create().name()"))
    }

    // A second runtime registers the same package and reaches the same process-wide types.
    HermesRuntime().use { runtime ->
      assertEquals(listOf("Gadgets"), runtime.moduleRegistry.register(gadgets))
      assertEquals("gadget", runtime.evaluateAsString("expo.modules.Gadgets.create().name()"))
    }
  }
}
