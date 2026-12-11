package io.github.expo.modules.v2.testapp

import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.modules.ModuleDefinition
import io.github.expo.modules.v2.ExpoTypeIndex
import io.github.expo.modules.v2.testsupport.ExpoHermes
import io.github.expo.modules.v2.testsupport.HermesRuntime
import kotlin.test.Test
import kotlin.test.assertEquals

/**
 * Which classes each step of an app's startup loads, and which wait until they are used.
 *
 * The fixture in `loadprobe` is loaded through [RecordingLoader], which defines that package's classes
 * itself and records each one: other tests in this JVM cannot have loaded them already, and the API
 * and Hermes classes still come from the shared parent, so JNI keeps working. It defines the
 * compilation's type index too, so the index looks the probe's classes up in this loader.
 *
 * This pins today's behaviour on the desktop JVM. Two steps load more than they use - marked
 * NOT YET LAZY below - and a change that makes them lazy should tighten these expectations.
 */
class ClassLoadingTest {
  private class RecordingLoader(parent: ClassLoader, private val prefix: String) : ClassLoader(parent) {
    private val loaded = mutableListOf<String>()

    override fun loadClass(name: String, resolve: Boolean): Class<*> {
      val ownsIt = name.startsWith(prefix) || name.startsWith(TYPE_INDEX_PREFIX)
      if (!ownsIt) {
        return super.loadClass(name, resolve)
      }
      synchronized(getClassLoadingLock(name)) {
        findLoadedClass(name)?.let { return it }
        val bytes = checkNotNull(parent.getResourceAsStream(name.replace('.', '/') + ".class")) {
          "$name is not on the test classpath"
        }.use { it.readBytes() }
        if (name.startsWith(prefix)) {
          // The package's type index is named after a hash; record it as what it is.
          loaded += if (PACKAGE_INDEX in name) PACKAGE_INDEX_TOKEN else name.removePrefix(prefix)
        }
        return defineClass(name, bytes, 0, bytes.size)
      }
    }

    companion object {
      /** The compilation's type index, which hands out the probe package's lookup. */
      const val TYPE_INDEX_PREFIX = "io.github.expo.modules.v2.hints.types_"
      const val PACKAGE_INDEX = "types\$ExpoModulesV2\$"
      const val PACKAGE_INDEX_TOKEN = "<the package's type index>"
    }

    /** The classes loaded since the last call. */
    fun drain(): Set<String> = loaded.toSet().also { loaded.clear() }
  }

  @Test
  fun `each startup step loads only what it needs, except where noted`() {
    ExpoHermes.ensureLoaded()
    val loader = RecordingLoader(javaClass.classLoader, "io.github.expo.modules.v2.testapp.loadprobe.")
    val entry = loader.loadClass("io.github.expo.modules.v2.testapp.loadprobe.ProbeEntry")
    loader.drain()

    val probe = entry.getField("INSTANCE").get(null)

    // Discovery of shared objects, records and unions: an index by class name. Building and registering
    // it loads none of the probe's classes.
    ExpoTypes.register(entry.getMethod("types").invoke(probe) as ExpoTypeIndex)
    assertEquals(emptySet(), loader.drain())

    // Discovery of modules: the definitions, and the module classes their constructors name with a
    // class literal.
    @Suppress("UNCHECKED_CAST")
    val definitions = entry.getMethod("definitions").invoke(probe) as List<ModuleDefinition<*>>
    assertEquals(
      setOf(
        "ProbeModule\$ModuleDefinition\$ExpoModulesV2",
        "ProbeModule",
        "UnusedProbeModule\$ModuleDefinition\$ExpoModulesV2",
        "UnusedProbeModule",
      ),
      loader.drain(),
    )

    HermesRuntime().use { runtime ->
      // NOT YET LAZY: creating a module runs its static initializer, which builds the `type$N`
      // descriptors - and they hold class literals of every shared object and record its functions
      // mention, though nothing has read the module yet.
      definitions.forEach { runtime.moduleRegistry.register(it) }
      assertEquals(setOf("ProbePoint", "ProbeItem"), loader.drain())

      // NOT YET LAZY: listing the views - which the host does before the first surface - builds
      // every view's definition, and each takes its props decoder, loading the props class too,
      // even for a view no surface ever shows.
      val views = runtime.moduleRegistry.views()
      assertEquals(
        setOf(
          "ProbeView\$ViewDefinition\$ExpoModulesV2",
          "ProbeProps",
          "ProbeProps\$Companion",
          "ProbeProps\$ViewPropsDecoder\$ExpoModulesV2",
          "UnusedView\$ViewDefinition\$ExpoModulesV2",
          "UnusedProps",
          "UnusedProps\$Companion",
          "UnusedProps\$ViewPropsDecoder\$ExpoModulesV2",
        ),
        loader.drain(),
      )
      views.forEach { it.componentName; it.definition.decoder }
      assertEquals(emptySet(), loader.drain(), "names and decoders are already loaded")

      // Reading the module defines it: the shared classes, records and unions its exports name are
      // looked up in the index and registered - none of it for the module nobody reads.
      runtime.evaluate("expo.modules.Probe")
      assertEquals(
        setOf(
          // The first lookup loads the package's index, which loaded nothing before.
          RecordingLoader.PACKAGE_INDEX_TOKEN,
          "ProbeItem\$SharedObjectDefinition\$ExpoModulesV2",
          "ProbePoint\$Companion",
          "ProbePoint\$RecordCodec\$ExpoModulesV2",
          "ListedItem",
          "ListedItem\$SharedObjectDefinition\$ExpoModulesV2",
        ),
        loader.drain(),
      )

      // Calls load nothing more: the module defined everything they need.
      assertEquals(42, runtime.evaluate("expo.modules.Probe.answer()").getInt())
      assertEquals(1, runtime.evaluate("expo.modules.Probe.item().value()").getInt())
      assertEquals(emptySet(), loader.drain())

      // A view class loads only when a view of it is created.
      views.first { !it.isDefault && it.definition.jsName == "ProbeView" }.definition.createView("context")
      assertEquals(setOf("ProbeView"), loader.drain())
    }
  }
}
