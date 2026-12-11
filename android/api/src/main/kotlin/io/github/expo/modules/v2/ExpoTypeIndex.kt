package io.github.expo.modules.v2

import io.github.expo.modules.v2.records.RecordCodec
import io.github.expo.modules.v2.sharedobjects.SharedObjectDefinition
import io.github.expo.modules.v2.sharedobjects.sharedObjectDefinition
import io.github.expo.modules.v2.unions.UnionCodec
import io.github.expo.modules.v2.views.GeneratedViewPropsDecoder

/**
 * The descriptions of `@ExpoSharedObject`, `@Record`, `@Union` and `@ViewProps` classes - a
 * [SharedObjectDefinition], a [RecordCodec], a [UnionCodec] or a [GeneratedViewPropsDecoder] - looked up by JVM class name only when
 * [ExpoTypes] first needs one. Creating or registering an index loads none of the classes it names.
 *
 * An index is the only way a class reaches [ExpoTypes]. The compiler plugin generates one per
 * compilation, an object in `io.github.expo.modules.v2.hints` whose [find] asks a lookup function in
 * each source file - a `when` over that file's classes, so it reaches private ones too.
 * `discoveredExpoTypes()` combines the compilations on the classpath with the one calling it. A class
 * described by hand goes in an index built with [of].
 */
abstract class ExpoTypeIndex {
  abstract fun find(className: String): Any?

  /** The definition of the shared object class named [className]. */
  fun sharedObjectDefinitionOf(className: String): SharedObjectDefinition? = find(className) as? SharedObjectDefinition

  /** The codec of the record class named [className]. */
  fun recordCodecOf(className: String): RecordCodec<*>? = find(className) as? RecordCodec<*>

  /** The codec of the union class named [className]. */
  fun unionCodecOf(className: String): UnionCodec<*>? = find(className) as? UnionCodec<*>

  /** The decoder of the `@ViewProps` class named [className]. */
  fun viewPropsDecoderOf(className: String): GeneratedViewPropsDecoder<*>? =
    find(className) as? GeneratedViewPropsDecoder<*>

  companion object {
    /** An index of no classes. */
    val EMPTY: ExpoTypeIndex = CombinedExpoTypeIndex(emptyList())

    /**
     * An index of [entries] written by hand: each a [SharedObjectDefinition] - see
     * [sharedObjectDefinition] - a [RecordCodec], a [UnionCodec] or a [GeneratedViewPropsDecoder].
     * Register it with [ExpoTypes.register] like a generated one.
     */
    fun of(vararg entries: Any): ExpoTypeIndex {
      val byName = HashMap<String, Any>(entries.size)
      for (entry in entries) {
        val name = describedClass(entry).name
        require(byName.put(name, entry) == null) { "$name is in the index more than once" }
      }
      return EntriesExpoTypeIndex(byName)
    }

    /** The class [entry] describes. Only an index's kinds of entry describe one. */
    internal fun describedClass(entry: Any): Class<*> = when (entry) {
      is SharedObjectDefinition -> entry.sharedClass
      is RecordCodec<*> -> entry.recordClass
      is UnionCodec<*> -> entry.unionClass
      is GeneratedViewPropsDecoder<*> -> entry.propsClass
      else -> throw IllegalArgumentException(
        "${entry.javaClass.name} is not a SharedObjectDefinition, RecordCodec, UnionCodec or " +
          "GeneratedViewPropsDecoder, so no index can hold it",
      )
    }
  }
}

/** The classes of every one of [indexes], asked in order. What `discoveredExpoTypes()` builds. */
class CombinedExpoTypeIndex(internal val indexes: List<ExpoTypeIndex>) : ExpoTypeIndex() {
  override fun find(className: String): Any? = indexes.firstNotNullOfOrNull { it.find(className) }
}

/** What [ExpoTypeIndex.of] builds. */
private class EntriesExpoTypeIndex(private val byName: Map<String, Any>) : ExpoTypeIndex() {
  override fun find(className: String): Any? = byName[className]
}
