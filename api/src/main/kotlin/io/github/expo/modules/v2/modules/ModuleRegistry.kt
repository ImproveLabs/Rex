package io.github.expo.modules.v2.modules

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.kolibri.binary.BinaryBuffer
import io.github.expo.modules.v2.ExpoContext
import io.github.expo.modules.v2.ExpoPackage
import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.binary.ModuleDescriptorEncoder
import io.github.expo.modules.v2.binary.newSharedView
import io.github.expo.modules.v2.core.ExpoModulesV2
import io.github.expo.modules.v2.views.ModuleView
import io.github.expo.modules.v2.views.ViewDefinition
import java.nio.BufferOverflowException

@CalledFromNative(by = "expo-modules-v2/jni/JModuleRegistry.h")
class ModuleRegistry internal constructor(private val context: ExpoContext) {
  private class Entry(
    val module: Module,
    /** The generated definition, or null for a module described by hand. */
    private val definition: ModuleDefinition<*>?,
    built: ModuleBuilder?,
  ) {
    lateinit var functions: List<ModuleFunctionDefinition>
      private set
    lateinit var properties: List<ModulePropertyDefinition>
      private set
    lateinit var sharedClasses: List<ModuleSharedClassDefinition>
      private set
    lateinit var events: List<ModuleEventDefinition>
      private set

    init {
      built?.let(::adopt)
    }

    /** The module's views, listed without defining the module. */
    val views: List<ViewDefinition> by lazy { definition?.views().orEmpty() }

    /** Defines the module, unless it already is. */
    fun define() {
      synchronized(this) {
        if (::functions.isInitialized) {
          return
        }

        adopt(ModuleBuilder().also(checkNotNull(definition)::define))
      }
    }

    private fun adopt(definition: ModuleBuilder) {
      properties = definition.properties
      sharedClasses = definition.sharedClasses
      events = definition.events
      functions = definition.functions
    }
  }

  /** Guarded by itself: the context reads it from any thread, and JavaScript from the JS thread. */
  private val modules = LinkedHashMap<String, Entry>()

  /** Registers [module], described by hand, as [name]. */
  fun register(name: String, module: Module, build: ModuleBuilder.() -> Unit) {
    add(
      name,
      module,
      definition = null,
      built = ModuleBuilder().apply(build)
    )
  }

  /**
   * Registers the module [definition] describes, created with [ModuleDefinition.createModule]. The
   * module is defined - its exports described - only when JavaScript first reads it.
   *
   * @return the name of the module, under which JavaScript reaches it in `expo.modules`.
   */
  fun register(definition: ModuleDefinition<*>): String = add(definition, definition.createModule())

  /**
   * Registers every module of [expoPackage], as [register] does each definition, and its shared
   * object, record, union and view props classes with [ExpoTypes] - one call per package from
   * `discoveredExpoPackages()`. The types are process-wide, so registering the package in another
   * runtime adds nothing to them.
   *
   * @return the names of the modules, in the package's order.
   */
  fun register(expoPackage: ExpoPackage): List<String> {
    ExpoTypes.register(expoPackage.types)
    return expoPackage.modules.map(::register)
  }

  /** Registers [module], an instance of the module [definition] describes. See [register]. */
  fun <M : Module> register(definition: ModuleDefinition<M>, module: M): String = add(definition, module)

  private fun add(definition: ModuleDefinition<*>, module: Module): String {
    require(definition.moduleClass.isInstance(module)) {
      "${module.javaClass.name} is not a ${definition.moduleClass.name}, the module $definition describes"
    }
    add(definition.name, module, definition, built = null)
    return definition.name
  }

  /**
   * The views of every registered module, in the order the modules were registered, under the names
   * React Native knows them by. The host registers each one with React Native before the first
   * surface starts.
   */
  fun views(): List<ModuleView> {
    val entries = synchronized(modules) { modules.entries.map { it.key to it.value } }
    return entries.flatMap { (name, entry) -> moduleViews(name, entry.views) }
  }

  /** Every registered module, in the order they were registered. */
  internal fun modules(): List<Module> = synchronized(modules) { modules.values.map { it.module } }

  /** The registered module of [type], or null when there is none. */
  internal fun <T : Module> module(type: Class<T>): T? {
    val module = synchronized(modules) { modules.values.firstOrNull { type.isInstance(it.module) }?.module }
    return module?.let(type::cast)
  }

  private fun add(name: String, module: Module, definition: ModuleDefinition<*>?, built: ModuleBuilder?) {
    synchronized(modules) {
      require(name !in modules) { "Module '$name' is already registered" }

      module.bindContext(context)
      modules[name] = Entry(module, definition, built)
    }
  }

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/jni/JModuleRegistry.h")
  private fun encodeModule(name: String): Any? {
    val entry = synchronized(modules) { modules[name] } ?: return null
    entry.define()
    try {
      ModuleDescriptorEncoder.encode(
        BinaryBuffer.newSharedView(),
        entry.functions,
        entry.properties,
        entry.sharedClasses,
        entry.events,
        moduleViews(name, entry.views),
      )
    } catch (overflow: BufferOverflowException) {
      throw IllegalArgumentException(
        "Module '$name' registration metadata does not fit in the fixed bridge buffer",
        overflow,
      )
    }
    return entry.module
  }

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/jni/JModuleRegistry.h")
  private fun encodeModuleNames(): Int {
    val buf = BinaryBuffer.newSharedView()

    try {
      buf.putStringCollection(synchronized(modules) { modules.keys.toList() })
    } catch (overflow: BufferOverflowException) {
      throw IllegalArgumentException(
        "The registered module names do not fit in the fixed bridge buffer",
        overflow,
      )
    }

    return buf.position
  }

  companion object {
    init {
      ExpoModulesV2.load()
    }

    /** The views of the module [name]: each under its own name, and the first as the default view too. */
    internal fun moduleViews(name: String, views: List<ViewDefinition>): List<ModuleView> {
      if (views.isEmpty()) {
        return emptyList()
      }
      val names = views.map { it.jsName }
      require(names.size == names.toSet().size) {
        "Module '$name' has more than one view named ${names.groupBy { it }.filterValues { it.size > 1 }.keys}"
      }
      return listOf(ModuleView(name, views.first(), isDefault = true)) +
        views.map { ModuleView(name, it, isDefault = false) }
    }
  }
}
