package io.github.expo.modules.v2.sharedobjects

import io.github.expo.modules.v2.converters.stringConverter
import io.github.expo.kolibri.CalledFromNative
import io.github.expo.kolibri.binary.BinaryBuffer
import io.github.expo.modules.v2.ExpoTypes
import io.github.expo.modules.v2.SharedObject
import io.github.expo.modules.v2.SharedRef
import io.github.expo.modules.v2.binary.ModuleDescriptorEncoder
import io.github.expo.modules.v2.binary.newSharedView
import io.github.expo.modules.v2.cache.MultiKeyCache
import io.github.expo.modules.v2.jni.jniDescriptor
import io.github.expo.modules.v2.jsi.JavaScriptRuntime
import io.github.expo.modules.v2.modules.ModuleBuilder
import io.github.expo.modules.v2.types.AnyType
import io.github.expo.modules.v2.types.TypeDescriptor
import java.nio.BufferOverflowException

@CalledFromNative(by = "expo-modules-v2/jni/JSharedObjectRegistry.h")
object SharedObjectRegistry {
  internal class ClassEntry(
    val id: SharedClassId,
    val sharedClass: Class<out SharedObject>,
    val jsName: String,
    /**
     * Whether the class overrides [SharedObject.getAdditionalMemoryPressure]. One that does not
     * always reports 0, so the native side skips asking each of its instances.
     */
    val reportsMemoryPressure: Boolean,
    describe: () -> ModuleBuilder,
  ) {
    /**
     * The class's exports, described when JavaScript first needs them. Any shared class they name is
     * looked up then, so describing can ask for any id.
     */
    // TODO(@lukmccall): use immutable structure instead of ModuleBuilder
    val definition: ModuleBuilder by lazy { describe().alsoDeclaringRefType(sharedClass) }
  }

  private val classes = MultiKeyCache<Class<*>, SharedClassId, ClassEntry>()

  init {
    register("SharedRef", SharedRef::class.java, reportsMemoryPressure = false)
  }

  /**
   * Registers the class [definition] describes. It gets its id now and is described only when
   * JavaScript first needs it, so classes may name each other - or themselves - in any order.
   * Registering a class again does nothing.
   *
   * @return the class's id.
   */
  @JvmStatic
  fun register(definition: SharedObjectDefinition): Int = synchronized(this) {
    classes.get(definition.sharedClass)?.let { return it.id.value }

    val entry = ClassEntry(
      id = SharedClassId.next(),
      sharedClass = definition.sharedClass,
      jsName = definition.jsName,
      reportsMemoryPressure = definition.reportsMemoryPressure,
      describe = { ModuleBuilder().also(definition::define) },
    )
    classes.put(entry.sharedClass, entry.id, entry)
    entry.id.value
  }

  /**
   * Registers a class described by hand. Nothing checks whether it overrides
   * [SharedObject.getAdditionalMemoryPressure], so by default each instance is asked. [build] runs now,
   * before the class is registered, so every shared class it names has to be registered first.
   */
  fun register(
    jsName: String,
    sharedClass: Class<out SharedObject>,
    reportsMemoryPressure: Boolean = true,
    build: ModuleBuilder.() -> Unit = {},
  ): Int {
    classes.get(sharedClass)?.let { return it.id.value }
    val built = ModuleBuilder().apply(build)
    return synchronized(this) {
      classes.get(sharedClass)?.let { return it.id.value }
      val entry = ClassEntry(SharedClassId.next(), sharedClass, jsName, reportsMemoryPressure) { built }
      classes.put(sharedClass, entry.id, entry)
      entry.id.value
    }
  }

  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JSharedObjectRegistry.h")
  fun sharedClassOf(classId: Int): Class<*>? = classes.get(SharedClassId(classId))?.sharedClass

  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JSharedObjectRegistry.h")
  fun classDescriptorOf(classId: Int): String? = sharedClassOf(classId)?.jniDescriptor

  internal fun classIdFor(sharedClass: Class<out SharedObject>): SharedClassId = entryFor(sharedClass).id

  /** The registered class [sharedClass], without looking it up in any index. */
  internal fun entryOrNull(sharedClass: Class<out SharedObject>): ClassEntry? = classes.get(sharedClass)

  /** The class [sharedClass], registered now from the first index that has its definition if need be. */
  private fun entryFor(sharedClass: Class<out SharedObject>): ClassEntry {
    entryOrNull(sharedClass)?.let { return it }
    val definition = ExpoTypes.sharedObjectDefinitionOf(sharedClass) ?: throw notRegistered(sharedClass)
    register(definition)
    return checkNotNull(entryOrNull(sharedClass))
  }

  private fun notRegistered(sharedClass: Class<out SharedObject>) = IllegalArgumentException(
    "${sharedClass.name} is not a registered shared object class, and no registered index has it. " +
      "${ExpoTypes.REGISTER_HINT}, or register a class described by hand with " +
      "SharedObjectRegistry.register(name, ${sharedClass.simpleName}::class.java) { ... }",
  )

  private fun ModuleBuilder.alsoDeclaringRefType(
    sharedClass: Class<out SharedObject>,
  ): ModuleBuilder = apply {
    // TODO(@lukmccall): Remove this check
    if (SharedRef::class.java.isAssignableFrom(sharedClass)) {
      property(
        "nativeRefType",
        AnyType(TypeDescriptor.Simple(String::class.java, false, stringConverter(false)))
      )
    }
  }

  /**
   * The class id of [instance]'s shared class. The native side calls this once per instance, when
   * it builds the instance's native state; the per-instance id itself lives on
   * [io.github.expo.modules.v2.ExpoObject.objectId] and is managed natively. An instance that has
   * no context yet is bound to the context of the calling JS thread's runtime here.
   */
  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JSharedObjectRegistry.h")
  fun classIdOf(instance: SharedObject): Int {
    // This runs on the JS thread of the runtime the instance is crossing into, so an instance made
    // off that thread without a context, or whose context is closed, gets one here. One that
    // belongs to a different live context throws, which JavaScript sees as the call failing.
    JavaScriptRuntime.current?.context?.let(instance::bindContext)
    return entryFor(instance.javaClass).id.value
  }

  /**
   * Runs the release hook. The native side calls this exactly once per native state, guarded by
   * that state's released flag, so no idempotency guard is needed here.
   */
  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JSharedObjectRegistry.h")
  fun release(instance: SharedObject) {
    // A released object has no JavaScript side left to emit to, so nothing observes its events.
    instance.events?.forEach { it.detachAll() }
    instance.sharedObjectDidRelease()
  }

  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JSharedObjectRegistry.h")
  fun encodeClass(classId: Int): String? {
    val entry = classes.get(SharedClassId(classId)) ?: return null

    try {
      ModuleDescriptorEncoder.encodeSharedClass(
        BinaryBuffer.newSharedView(),
        entry.definition.functions,
        entry.definition.properties,
        entry.definition.events,
        entry.reportsMemoryPressure,
      )
    } catch (overflow: BufferOverflowException) {
      throw IllegalArgumentException(
        "Shared object class '${entry.jsName}' metadata does not fit in the fixed bridge buffer",
        overflow,
      )
    }

    return entry.jsName
  }
}
