package io.github.expo.modules.v2.records

import io.github.expo.modules.v2.cache.Cache
import io.github.expo.kolibri.CalledFromNative
import io.github.expo.modules.v2.ExpoTypes

@CalledFromNative(by = "expo-modules-v2/jni/JRecordRegistry.h")
object RecordRegistry {
  private val byClass = Cache<Class<*>, RecordType<*>>()
  private val byId = Cache<SchemaId, RecordType<*>>()

  @Volatile
  private var _nextRecordId = SchemaId(1)

  private val nextRecordId: SchemaId
    get() {
      return _nextRecordId++
    }

  fun register(codec: RecordCodec<*>) {
    requireNotNull(codec.recordClass) {
      "${codec.javaClass.name} ran `RecordRegistry.register(this)` before `recordClass` was " +
        "initialized - declare `override val recordClass` above the `init` block"
    }
    registerCodec(codec)
  }

  /** The type of [codec], registered now if this is its first use - a generated codec registers so. */
  internal fun <T : Record> typeFor(codec: RecordCodec<T>): RecordType<T> =
    existingTypeFor(codec) ?: registerIfAbsent(codec)

  internal fun typeFor(schemaId: SchemaId): RecordType<*> =
    byId.get(schemaId) ?: throw IllegalStateException(
      "Unknown external schema id $schemaId - register it via RecordRegistry.register first",
    )

  /**
   * The registered [RecordType] for [clazz], or `null` when the class is not a record.
   *
   * Nothing registers itself: on a miss, the codec is looked up by class name in the indexes
   * registered with [ExpoTypes] - `discoveredExpoTypes()` - and registered now.
   *
   * The [Record] guard is what keeps the name lookup off the hot path.
   * [io.github.expo.modules.v2.types.DynamicTypes.kindOf] classifies every object crossing an `ANY` slot and
   * falls through to here for anything it does not recognise - a lambda, a `Set`, any user class -
   * and none of those can be a record. ([dynamicRecordToMap] never reaches this at all: it runs
   * only after `kindOf` already answered `RECORD`, so `byClass` has the class by then.)
   */
  internal fun typeFor(clazz: Class<*>): RecordType<*>? =
    byClass.get(clazz) ?: lookUp(clazz)

  private fun lookUp(clazz: Class<*>): RecordType<*>? {
    if (!Record::class.java.isAssignableFrom(clazz)) {
      return null
    }
    return ExpoTypes.recordCodecOf(clazz)?.let { registerIfAbsent(it) }
  }

  /** Registers [codec] unless it already is - a lookup or a first use that races another one. */
  @Synchronized
  private fun <T : Record> registerIfAbsent(codec: RecordCodec<T>): RecordType<T> =
    existingTypeFor(codec) ?: registerCodec(codec)

  /** The schema id of the record class [clazz], whose codec is looked up in the index first if it must be. */
  fun schemaIdOf(clazz: Class<*>): Int =
    requireNotNull(typeFor(clazz)) { "${clazz.name} is not a record" }.schemaId.value

  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JRecordRegistry.h")
  fun dynamicRecordToMap(value: Any): Map<String, Any?>? {
    val type = typeFor(value.javaClass)
      ?: return null

    return type.anyCodec.toMap(value as Record)
  }

  @JvmStatic
  @CalledFromNative(by = "expo-modules-v2/jni/JRecordRegistry.h")
  fun fetchSchema(schemaId: Int): RecordSchemaData {
    val type = typeFor(SchemaId(schemaId))
    return type.toData()
  }

  @Synchronized
  private fun <T : Record> registerCodec(codec: RecordCodec<T>): RecordType<T> {
    existingTypeFor(codec)?.let {
      error("Codec has been registered before")
    }

    val schemaId = nextRecordId
    return RecordType(schemaId, codec).also { type ->
      byClass.put(codec.recordClass, type)
      byId.put(schemaId, type)
    }
  }

  private fun <T : Record> existingTypeFor(codec: RecordCodec<T>): RecordType<T>? {
    val existing = byClass.get(codec.recordClass) ?: return null
    require(existing.codec === codec) {
      "Class ${codec.recordClass.name} is already registered with a different RecordCodec"
    }
    @Suppress("UNCHECKED_CAST")
    return existing as RecordType<T>
  }
}
