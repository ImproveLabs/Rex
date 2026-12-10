package io.github.expo.modules.v2

import io.github.expo.kolibri.CalledFromNative
import io.github.expo.kolibri.binary.BinaryBuffer
import io.github.expo.modules.v2.binary.ModuleDescriptorEncoder
import io.github.expo.modules.v2.binary.newSharedView
import io.github.expo.modules.v2.jni.jniDescriptor
import io.github.expo.modules.v2.jsi.JavaScriptRuntime
import io.github.expo.modules.v2.records.Record
import io.github.expo.modules.v2.records.RecordCodec
import io.github.expo.modules.v2.records.RecordSchemaData
import io.github.expo.modules.v2.records.RecordType
import io.github.expo.modules.v2.records.SchemaId
import io.github.expo.modules.v2.sharedobjects.SharedClass
import io.github.expo.modules.v2.sharedobjects.SharedClassId
import io.github.expo.modules.v2.sharedobjects.SharedObjectDefinition
import io.github.expo.modules.v2.sharedobjects.sharedObjectDefinition
import io.github.expo.modules.v2.unions.Union
import io.github.expo.modules.v2.unions.UnionCodec
import io.github.expo.modules.v2.unions.UnionType
import io.github.expo.modules.v2.views.GeneratedViewPropsDecoder
import java.nio.BufferOverflowException
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Every shared object, record, union and view props class the bridge knows, looked up in the
 * registered [ExpoTypeIndex]es - the only place they come from - the first time one is needed.
 *
 * A host registers `discoveredExpoTypes()` here at startup, or registers its packages with
 * [ModuleRegistry.register][io.github.expo.modules.v2.modules.ModuleRegistry.register], which registers
 * each package's types. Nothing in an index is loaded until a class is needed; then the class gets
 * what the bridge keys it by - a shared class id or a record schema id - and keeps it for the life of
 * the process.
 */
@CalledFromNative(by = "expo-modules-v2/jni/JExpoTypes.h")
object ExpoTypes {
  // region Indexes

  /** The types every host has, ahead of any registered index. */
  private val builtIn = ExpoTypeIndex.of(
    sharedObjectDefinition("SharedRef", SharedRef::class.java, reportsMemoryPressure = false),
  )

  /** Leaf indexes only: a combined index is registered as its parts, so one in two of them counts once. */
  private val indexes = CopyOnWriteArrayList<ExpoTypeIndex>(listOf(builtIn))

  /**
   * Adds [index] to where classes are looked up. Registering the same index again does nothing, and
   * neither does registering one whose compilations are all registered already - the app's
   * `discoveredExpoTypes()` and a package's types overlap, and that is fine.
   */
  fun register(index: ExpoTypeIndex) {
    if (index is CombinedExpoTypeIndex) {
      index.indexes.forEach(::register)
    } else {
      indexes.addIfAbsent(index)
    }
  }

  /**
   * The one [T] the registered indexes have for [type]. Every index is asked - once per class, the
   * answer is kept - so two that describe the class differently fail here instead of the order they
   * were registered in deciding.
   */
  private inline fun <reified T : Any> find(type: Class<*>): T? {
    var match: T? = null
    for (index in indexes) {
      // A class of the same name from another class loader is a different class.
      val entry = (index.find(type.name) as? T)?.takeIf { ExpoTypeIndex.describedClass(it) == type } ?: continue
      require(match == null || match === entry) {
        "${type.name} has two different ${T::class.simpleName}s in the registered type indexes: $match and $entry"
      }
      match = entry
    }
    return match
  }

  /** The hint every "not registered" message ends with. */
  internal const val REGISTER_HINT =
    "Register discoveredExpoTypes() at startup - ExpoTypes.register(index) - from the compilation " +
      "that sees every annotated class, or a class described by hand in an ExpoTypeIndex.of(...)"

  // endregion

  // region Shared objects

  private val sharedClasses = NumberedTypeTable<SharedClass>()

  /**
   * The id of [sharedClass], looked up and given one now if this is the first time. The class is
   * described only when JavaScript first needs it, so classes may name each other - or themselves -
   * in any order.
   */
  internal fun sharedClassIdOf(sharedClass: Class<out SharedObject>): SharedClassId {
    sharedClasses[sharedClass]?.let { return it.id }
    val definition = find<SharedObjectDefinition>(sharedClass) ?: throw IllegalArgumentException(
      "${sharedClass.name} is not a registered shared object class, and no registered index has it. " +
        REGISTER_HINT,
    )
    return sharedClasses.getOrAdd(sharedClass) { id -> SharedClass(SharedClassId(id), definition) }.id
  }

  /** The shared class [sharedClass] if it has been needed already, without looking it up. */
  internal fun sharedClassOrNull(sharedClass: Class<out SharedObject>): SharedClass? = sharedClasses[sharedClass]

  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JExpoTypes.h")
  private fun sharedClassOf(classId: Int): Class<*>? = sharedClasses[classId]?.sharedClass

  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JExpoTypes.h")
  private fun classDescriptorOf(classId: Int): String? = sharedClassOf(classId)?.jniDescriptor

  /**
   * The class id of [instance]'s shared class. The native side calls this once per instance, when
   * it builds the instance's native state; the per-instance id itself lives on
   * [ExpoObject.objectId] and is managed natively. An instance that has no context yet is bound to
   * the context of the calling JS thread's runtime here.
   */
  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JExpoTypes.h")
  private fun classIdOf(instance: SharedObject): Int {
    // This runs on the JS thread of the runtime the instance is crossing into, so an instance made
    // off that thread without a context, or whose context is closed, gets one here. One that
    // belongs to a different live context throws, which JavaScript sees as the call failing.
    JavaScriptRuntime.current?.context?.let(instance::bindContext)
    return sharedClassIdOf(instance.javaClass).value
  }

  /**
   * Runs the release hook. The native side calls this exactly once per native state, guarded by
   * that state's released flag, so no idempotency guard is needed here.
   */
  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JExpoTypes.h")
  private fun release(instance: SharedObject) {
    // A released object has no JavaScript side left to emit to, so nothing observes its events.
    instance.events?.forEach { it.detachAll() }
    instance.sharedObjectDidRelease()
  }

  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JExpoTypes.h")
  private fun encodeClass(classId: Int): String? {
    val sharedClass = sharedClasses[classId] ?: return null

    try {
      ModuleDescriptorEncoder.encodeSharedClass(
        BinaryBuffer.newSharedView(),
        sharedClass.exports.functions,
        sharedClass.exports.properties,
        sharedClass.exports.events,
        sharedClass.definition.reportsMemoryPressure,
      )
    } catch (overflow: BufferOverflowException) {
      throw IllegalArgumentException(
        "Shared object class '${sharedClass.jsName}' metadata does not fit in the fixed bridge buffer",
        overflow,
      )
    }

    return sharedClass.jsName
  }

  // endregion

  // region Records

  private val records = NumberedTypeTable<RecordType<*>>()

  /**
   * The type of the record class [clazz], or `null` when the class is not a record any index has.
   * Its codec is looked up and given a schema id now if this is the first time.
   *
   * The [Record] guard is what keeps the name lookup off the hot path.
   * [io.github.expo.modules.v2.types.DynamicTypes.kindOf] classifies every object crossing an `ANY` slot and
   * falls through to here for anything it does not recognise - a lambda, a `Set`, any user class -
   * and none of those can be a record.
   */
  internal fun recordTypeOf(clazz: Class<*>): RecordType<*>? {
    records[clazz]?.let { return it }
    if (!Record::class.java.isAssignableFrom(clazz)) {
      return null
    }
    return find<RecordCodec<*>>(clazz)?.let { recordTypeOf(it) }
  }

  /**
   * The type of [codec], given a schema id now if this is its first use - how a codec
   * `codecFor<T>()` handed out arrives. One for a class that already has a different codec is rejected.
   */
  @Suppress("UNCHECKED_CAST")
  internal fun <T : Record> recordTypeOf(codec: RecordCodec<T>): RecordType<T> {
    val type = records.getOrAdd(codec.recordClass) { id -> RecordType(SchemaId(id), codec) }
    require(type.codec === codec) {
      "Class ${codec.recordClass.name} is already registered with a different RecordCodec"
    }
    return type as RecordType<T>
  }

  internal fun recordTypeOf(schemaId: SchemaId): RecordType<*> =
    records[schemaId.value] ?: throw IllegalStateException(
      "Unknown external schema id $schemaId - no record class has been given it",
    )

  /** The schema id of the record class [clazz], whose codec is looked up in the indexes first if it must be. */
  fun schemaIdOf(clazz: Class<*>): Int =
    requireNotNull(recordTypeOf(clazz)) { "${clazz.name} is not a record" }.schemaId.value

  /** What native code needs to know of the record schema [schemaId]. */
  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JExpoTypes.h")
  fun fetchSchema(schemaId: Int): RecordSchemaData = recordTypeOf(SchemaId(schemaId)).toData()

  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JExpoTypes.h")
  fun dynamicRecordToMap(value: Any): Map<String, Any?>? {
    val type = recordTypeOf(value.javaClass) ?: return null
    return type.anyCodec.toMap(value as Record)
  }

  // endregion

  // region Unions

  private val unions = TypeTable<UnionType<*>>()

  /**
   * The type of the union class [clazz], or `null` when the class is not a union any index has. The
   * [Union] guard keeps every other class off the lookup. Native code never asks: a union's type codes
   * spell out its variants wherever it is used.
   */
  internal fun unionTypeOf(clazz: Class<*>): UnionType<*>? {
    unions[clazz]?.let { return it }
    if (!Union::class.java.isAssignableFrom(clazz)) {
      return null
    }
    return find<UnionCodec<*>>(clazz)?.let { codec -> unions.getOrAdd(clazz) { UnionType(codec) } }
  }

  // endregion

  // region View props

  private val viewPropsDecoders = TypeTable<GeneratedViewPropsDecoder<*>>()

  /** The decoder of the `@ViewProps` class [propsClass], or `null` when no index has one. */
  internal fun viewPropsDecoderOf(propsClass: Class<*>): GeneratedViewPropsDecoder<*>? =
    viewPropsDecoders[propsClass] ?: find<GeneratedViewPropsDecoder<*>>(propsClass)
      ?.let { decoder -> viewPropsDecoders.getOrAdd(propsClass) { decoder } }

  // endregion
}
