package io.github.expo.modules.v2.modules

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.kolibri.binary.BinaryBuffer
import io.github.expo.modules.v2.ExpoContext
import io.github.expo.modules.v2.Module
import io.github.expo.modules.v2.binary.ModuleDescriptorEncoder
import io.github.expo.modules.v2.binary.newSharedView
import io.github.expo.modules.v2.core.ExpoModulesV2
import io.github.expo.modules.v2.views.ModuleView
import io.github.expo.modules.v2.views.ViewType
import java.nio.BufferOverflowException

@CalledFromNative(by = "expo-modules-v2/jni/JModuleRegistry.h")
class ModuleRegistry internal constructor(private val context: ExpoContext) {
  private class Entry(
    val module: Module,
    definition: ModuleBuilder?
  ) {
    lateinit var functions: List<ModuleFunctionDefinition>
      private set
    lateinit var properties: List<ModulePropertyDefinition>
      private set
    lateinit var sharedClasses: List<ModuleSharedClassDefinition>
      private set
    lateinit var events: List<ModuleEventDefinition>

    /** Rex: the names of the `@RustOnly` events, which JavaScript is told it cannot listen to. */
    var rustOnlyEvents: List<String> = emptyList()
      private set

    init {
      definition?.let(::adopt)
    }

    /** The module's views, listed without defining the module. */
    val views: List<ViewType> by lazy { module.`views$ExpoModulesV2`() }

    /** Defines the module, registered as [name], unless it already is. */
    fun define(name: String) {
      synchronized(this) {
        if (::functions.isInitialized) {
          return
        }

        val builder = ModuleBuilder()
        val defined = module.`define$ExpoModulesV2`(builder)
        check(defined == name) {
          "${module.javaClass.name} reported the name '$name' but defined itself as '$defined'"
        }
        adopt(builder)
      }
    }

    // Rex: what only Rust calls or hears (`@RustOnly`) is not JavaScript's.
    private fun adopt(definition: ModuleBuilder) {
      val rustOnly = definition.rustOnly
      properties = definition.properties.filter { it.jsName !in rustOnly }
      sharedClasses = definition.sharedClasses
      events = definition.events.filter { it.jsName !in rustOnly }
      rustOnlyEvents = definition.events.map { it.jsName }.filter { it in rustOnly }
      functions = definition.functions.filter { it.jsName !in rustOnly }
    }
  }

  /** Guarded by itself: the context reads it from any thread, and JavaScript from the JS thread. */
  private val modules = LinkedHashMap<String, Entry>()

  fun register(name: String, module: Module, build: ModuleBuilder.() -> Unit) {
    add(name, module, ModuleBuilder().apply(build))
  }

  /**
   * Registers a module that declares its exports with [io.github.expo.modules.v2.JS]. The name and
   * every export come from the definition the compiler plugin generated on [module].
   *
   * @return the name of the module, under which JavaScript reaches it in `expo.modules`.
   */
  fun register(module: Module): String {
    module.`name$ExpoModulesV2`()?.let { name ->
      add(name, module, definition = null)
      return name
    }

    val builder = ModuleBuilder()
    val name = requireNotNull(module.`define$ExpoModulesV2`(builder)) {
      "${module.javaClass.name} is not annotated with @JS, so it declares no exports - annotate it, " +
        "or register it with register(name, module) { ... }"
    }
    add(name, module, builder)
    return name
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

  private fun add(name: String, module: Module, definition: ModuleBuilder?) {
    synchronized(modules) {
      require(name !in modules) { "Module '$name' is already registered" }

      // A module owned by a sharing context (Rex) keeps that context: this registry only serves it.
      val owner = module.contextOrNull
      if (owner == null || owner === context || !owner.sharesModules) {
        module.bindContext(context)
      }
      modules[name] = Entry(module, definition)
    }
  }

  @Suppress("unused")
  @CalledFromNative(by = "expo-modules-v2/jni/JModuleRegistry.h")
  private fun encodeModule(name: String): Any? {
    val entry = synchronized(modules) { modules[name] } ?: return null
    entry.define(name)
    try {
      ModuleDescriptorEncoder.encodeModule(
        BinaryBuffer.newSharedView(),
        entry.functions,
        entry.properties,
        entry.sharedClasses,
        entry.events,
        moduleViews(name, entry.views),
        entry.rustOnlyEvents,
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
    internal fun moduleViews(name: String, views: List<ViewType>): List<ModuleView> {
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
